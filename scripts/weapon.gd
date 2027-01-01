extends NetworkWeapon2D
class_name Weapon
## Arma del jugador, montada sobre NetworkWeapon2D.
##
## Flujo de un disparo: el cliente crea la bala al instante (para no esperar el
## ida y vuelta) y le pide permiso al servidor. El servidor revisa quién dispara,
## la cadencia, la munición y desde dónde sale; si cierra, la acepta y la replica
## a todos. Si no, la rechaza y la bala del cliente desaparece.
##
## [b]Dónde vive el estado del arma.[/b] El cargador, la recarga, el retroceso y
## el cono están en tres objetos de aritmética pura ([WeaponState], weapon_recoil.gd
## y weapon_bloom.gd) que **corren igual en todas las máquinas**, alimentados por
## el mismo input replicado y por los mismos ticks de disparo. Es el mismo
## argumento por el que el impacto contra el escenario lo resuelve cada peer por
## su cuenta: todos tienen la misma información, así que todos llegan a la misma
## conclusión sin mandarse nada.
##
## Eso no le quita autoridad al servidor. El que decide si una bala existe sigue
## siendo él: `_can_fire()` consulta **su** cargador y **su** cadencia, así que un
## cliente modificado que se invente munición se come un decline y su bala
## desaparece. La copia del cliente es predicción, igual que la posición.

## Enganches para sonido y efectos. El arma no sabe dibujar ni sonar: avisa y
## alguien más decide qué hacer con eso.
##
## Se emiten en **todas** las máquinas y para **todos** los personajes, no solo
## para el propio: el fogonazo y el sonido de un rival son la mitad de la
## información que uno tiene en un tiroteo. Quien escuche decide si le interesa.
##
## Hoy los consume `player.gd` para el fogonazo, el casquillo y el estampido. Los
## sonidos son placeholders sintetizados y se reemplazan cambiando un archivo, sin
## tocar código: ver weapon_audio.gd.
signal fired(def: Dictionary, tick: int)
signal reload_started(def: Dictionary, tick: int)
signal reload_finished(def: Dictionary, tick: int)

const BULLET_SCENE: PackedScene = preload("res://scenes/bullet.tscn")
const WeaponState := preload("res://scripts/weapon_state.gd")
const Recoil := preload("res://scripts/weapon_recoil.gd")
const Bloom := preload("res://scripts/weapon_bloom.gd")

## Compensación de lag. Se puede apagar para comparar el efecto.
@export var lag_compensation: bool = true

## [b]Ajustes del cono que son del jugador y no del arma.[/b] Lo que cambia de un
## arma a otra vive en el catálogo (`Weapons.FIELDS`, que además es lo que se
## puede tocar sin recompilar y lo que el servidor manda al entrar); estos tres
## describen cómo responde el personaje y valen igual con cualquier arma en la
## mano, así que van acá y se ajustan desde el Inspector.

## A partir de qué velocidad, en px/s, se considera que el jugador se está
## moviendo. Por debajo cuenta como quieto: caminar no puede ser gratis pero
## tampoco puede castigar el paso de acomodarse.
@export_range(0.0, 400.0, 5.0) var move_speed_threshold: float = 40.0

## Velocidad, en px/s, a la que el bloom por movimiento llega a su máximo. Es la
## velocidad de carrera del personaje (`Tuning.speed`): correr a fondo paga todo
## el `bloom_move` del arma, y la mitad de eso paga la mitad.
@export_range(50.0, 1200.0, 10.0) var move_speed_reference: float = 420.0

## Ticks quieto y sin disparar tras los que el cono vuelve a cero de golpe, para
## que el tiro de apertura salga clavado. 30 ticks son medio segundo: alcanza para
## premiar al que se detiene a tirar y no tanto como para que se sienta una espera.
@export_range(0, 180, 1) var first_shot_reset_delay: int = 30

## Ticks que un click de un arma semiautomática queda esperando a que se libere el
## enfriamiento.
##
## [b]Es lo que hace que el arma no se sienta sorda.[/b] Sin esto, un click que cae
## dos ticks antes de que termine el cooldown se pierde entero y el jugador tiene
## que volver a apretar: a 300 RPM eso es un tiro perdido cada tanto sin ninguna
## razón visible. Con el buffer, el disparo sale en el primer tick en que es
## legal. No regala cadencia —`WeaponState.can_fire` sigue siendo el que manda— ni
## convierte el arma en automática, porque solo se arma en el flanco de apretar.
@export_range(0, 20, 1) var trigger_buffer_ticks: int = 6

## Techo de rebobinado. Es hasta qué ping el servidor está dispuesto a darle la
## razón al tirador; más allá, el jugador con lag tiene que liderar el tiro. Sin
## este límite, alguien con ping altísimo podría matar gente que ya se movió
## hace rato.
const MAX_COMPENSATION_TICKS: int = 30

## Cada cuántos ticks el servidor le manda al dueño su munición autoritativa.
## Medio segundo: no es un canal de estado, es una red de contención para el caso
## en que un decline haya dejado las dos cuentas separadas.
const SYNC_TICKS: int = 30

## Cuántos ticks se vigila un disparo por si el servidor lo rechaza. Es de sobra
## para cualquier RTT jugable; pasado eso, si no llegó un decline es que se
## aceptó.
const DECLINE_WATCH_TICKS: int = 90

var state := WeaponState.new()
var _recoil := Recoil.new()
var _bloom := Bloom.new()

## Si el gatillo venía apretado el tick anterior. Solo lo usa el dueño, para
## distinguir un disparo suelto de uno sostenido en las armas semiautomáticas.
var _shoot_was_held: bool = false

## Tick del click que todavía está esperando que se libere el enfriamiento, o
## NEVER si no hay ninguno. Solo lo usa el dueño: ver `trigger_buffer_ticks`.
var _trigger_tick: int = WeaponState.NEVER

## Perdigones que no son el proyectil que netfox sigue, agrupados por el id del
## disparo. Ver [method _sweep_declined].
var _extra_pellets: Array[Dictionary] = []

var _last_sync_tick: int = 0

@onready var _player: Player = get_parent()


func _ready() -> void:
	# El cliente predice y el servidor corrige, así que la posición desde donde
	# dice disparar nunca coincide exacto: el margen tiene que cubrir el
	# adelanto de la predicción sin permitir disparar desde la otra punta.
	distance_threshold = 64.0

	if OS.get_cmdline_user_args().has("--no-lag-comp"):
		lag_compensation = false

	state.configure(Weapons.count(), Weapons.magazine_sizes(), Weapons.starting_reserves())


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
##
## Con el retroceso vale lo mismo y por partida doble: el desvío se calcula a
## partir de este tick, así que un tick equivocado manda la bala a otro lado.
func fire() -> Node2D:
	if not can_fire():
		return null

	_weapon._fired_tick = NetworkTime.tick
	return super()


# ---------------------------------------------------------------------------
# Estado del arma. Lo llama el personaje una vez por tick de red.
# ---------------------------------------------------------------------------

## Avanza cargador y recarga hasta [param tick]. Corre en todas las máquinas.
func advance_state(tick: int) -> void:
	# El catálogo puede cambiar de tamaño en vivo: lo relee el panel de debug y
	# lo manda el servidor al entrar. Se compara el tamaño antes de pedir los
	# cargadores porque armar ese arreglo asigna memoria, y esto corre una vez
	# por jugador y por tick: con la partida llena son 600 asignaciones por
	# segundo tiradas a la basura, en una máquina que ya va justa de CPU.
	if state.magazines.size() != Weapons.count():
		state.configure(Weapons.count(), Weapons.magazine_sizes(), Weapons.starting_reserves())

	var def := _player.weapon_def()
	var was_reloading := state.state == WeaponState.RELOADING
	state.advance(tick, def)
	if was_reloading and state.state != WeaponState.RELOADING:
		reload_finished.emit(def, tick)

	# El cono se cierra y la ráfaga se corta en todas las máquinas, con los mismos
	# ticks y la misma velocidad replicada: es el mismo argumento que el cargador.
	_bloom.settle(
		tick, def, NetworkTime.ticktime, _is_moving(), first_shot_reset_delay
	)

	# Las dos solo tienen algo que hacer en la máquina del tirador y en el
	# servidor respectivamente, y las dos recorren o arman cosas: se preguntan
	# antes de entrar para no pagarlas una vez por jugador y por tick.
	if not _extra_pellets.is_empty():
		_sweep_declined()

	if multiplayer.is_server():
		_push_sync(tick)


## Intenta disparar con el gatillo en [param held]. Solo la llama el dueño.
##
## Un arma automática dispara mientras esté apretado; una semiautomática, solo en
## el flanco. Se resuelve acá y no en el servidor porque no da ventaja: sostener
## el gatillo de un arma semiautomática daría la misma cadencia que ya se
## consigue apretando rápido, y `_can_fire()` la acota igual del lado del
## servidor.
##
## La automática no necesita buffer: el pedido llega en cada tick mientras el
## gatillo esté apretado, así que ya sale en el primer tick legal. La
## semiautomática sí, porque su pedido es un flanco que ocurre una sola vez —ver
## `trigger_buffer_ticks`.
func try_fire(held: bool) -> void:
	var def := _player.weapon_def()
	var pressed := held and not _shoot_was_held
	_shoot_was_held = held

	# Curándose no hay arma. Un click hecho en el medio tampoco queda guardado.
	if _player.is_healing():
		_trigger_tick = WeaponState.NEVER
		return

	if def["automatic"]:
		if held:
			fire()
		return

	if pressed:
		_trigger_tick = NetworkTime.tick

	if _trigger_tick == WeaponState.NEVER:
		return

	# El click vence solo. Sin esto, un click hecho con el cargador vacío quedaría
	# guardado y saldría solo al terminar la recarga, que es un disparo que el
	# jugador no pidió en ese momento.
	if NetworkTime.tick - _trigger_tick > trigger_buffer_ticks:
		_trigger_tick = WeaponState.NEVER
		return

	if fire() != null:
		_trigger_tick = WeaponState.NEVER


## Pedido de recarga sostenido (la tecla R apretada).
##
## Se pasa el pedido crudo y no un flanco: [WeaponState] ya ignora el pedido si
## está recargando o si el cargador está lleno, así que dejar la tecla apretada
## no reinicia nada. Con la escopeta, además, es lo que hace que sostener R siga
## metiendo balas de a una sin tener que zapatear la tecla.
func request_reload(tick: int, wanted: bool) -> void:
	if not wanted:
		return

	var def := _player.weapon_def()
	if state.request_reload(tick, def):
		reload_started.emit(def, tick)


## Deja solo lo del comienzo de la partida. Corre en todas las máquinas.
func reset_inventory() -> void:
	state.reset(Weapons.magazine_sizes(), Weapons.starting_reserves())


## Entra un arma, o munición de una que ya estaba. Lo decide el servidor y lo aplican
## todos: la recarga de un rival también depende de cuánta reserva le queda.
##
## [b]Viaja lo que se suma y no el total.[/b] El servidor va un viaje atrasado, así que
## su total no incluye las balas que el dueño acaba de tirar; una suma se puede aplicar
## en cualquier momento y las dos cuentas siguen coincidiendo.
@rpc("authority", "call_local", "reliable")
func grant(index: int, fresh: bool, magazine: int, bullets: int, silent: bool) -> void:
	if fresh:
		state.give_weapon(index, magazine, bullets)
	else:
		var before := state.reserves[index]
		state.add_reserve(index, bullets, int(Weapons.get_def(index)["ammo_max"]))
		bullets = state.reserves[index] - before

	if not silent and _player.is_local_player():
		var loot: Node = get_tree().current_scene.get("loot")
		if loot != null:
			loot.tell(index, fresh, bullets)


## Le pasa a [param peer], que recién entra, la munición de este personaje.
func push_inventory(peer: int) -> void:
	_adopt_inventory.rpc_id(peer, state.magazines, state.reserves)


@rpc("authority", "reliable")
func _adopt_inventory(magazines: PackedInt32Array, reserves: PackedInt32Array) -> void:
	if magazines.size() == state.magazines.size():
		state.magazines = magazines
		state.reserves = reserves


## El personaje volvió a la vida: la pistola llena, el resto como estaba, y sin retroceso
## acumulado. Corre en todas las máquinas, disparado por el estado sincronizado,
## así que el servidor y el cliente llegan a lo mismo sin mandarse nada.
func on_respawn() -> void:
	state.refill(Weapons.magazine_sizes())
	_recoil.reset(NetworkTime.tick)
	_bloom.reset(NetworkTime.tick)
	_shoot_was_held = false
	_trigger_tick = WeaponState.NEVER


## El personaje cambió de arma. Cancela la recarga y borra el retroceso: lo
## acumulado era del arma anterior.
func on_weapon_changed(slot: int, tick: int) -> void:
	state.select(slot, tick)
	_recoil.reset(tick)
	_bloom.reset(tick)
	_shoot_was_held = false
	_trigger_tick = WeaponState.NEVER


## Retroceso acumulado ahora mismo, en grados. Para el HUD y el panel de debug.
func recoil_degrees() -> float:
	return _recoil.amount_at(NetworkTime.tick, _player.weapon_def())


## Bloom acumulado ahora mismo, en grados, sin la parte del movimiento.
func bloom_degrees() -> float:
	return _bloom.amount_at(NetworkTime.tick, _player.weapon_def(), NetworkTime.ticktime)


## Semiángulo del cono con el que saldría un disparo hecho ahora, en grados.
##
## Es el número que abre la mira: dispersión propia del arma + bloom acumulado +
## lo que suma estar corriendo. Que la mira muestre exactamente esto es lo que
## vuelve el sistema **predecible** — sin verlo, el bloom se siente como que el
## juego falla los tiros por su cuenta.
func cone_degrees() -> float:
	var def := _player.weapon_def()
	if def.get("pinpoint", false):
		return 0.0

	return float(def["spread_degrees"]) + _bloom.next(
		NetworkTime.tick, def, NetworkTime.ticktime, _move_ratio()
	)


## El mismo retroceso pero en radianes y con el signo que le toca según a qué
## lado apunte el personaje, listo para girar el dibujo del brazo.
##
## Es solo la parte vertical: la horizontal y la dispersión son por proyectil y
## no tendría sentido dibujarlas, porque el arma es una sola y los perdigones son
## ocho.
func visual_recoil(aim: Vector2) -> float:
	var facing := -1.0 if aim.x >= 0.0 else 1.0
	return deg_to_rad(facing * recoil_degrees())


# ---------------------------------------------------------------------------
# Lo que el dibujo necesita saber de la recarga.
#
# Son cuatro consultas sueltas y no un diccionario a propósito: esto lo pide el
# rig una vez por tick y por personaje, y armar un diccionario ahí son cientos de
# asignaciones por segundo tiradas a la basura en una partida llena. Es el mismo
# motivo por el que `advance_state` se fija el tamaño del catálogo antes de pedir
# los cargadores.
#
# Nada de esto es estado nuevo: sale de WeaponState, que ya corre igual en todas
# las máquinas. El rig de un rival llega a la misma pose que su dueño sin que
# viaje un solo dato de animación.
# ---------------------------------------------------------------------------

func reload_active() -> bool:
	return state.state == WeaponState.RELOADING


## Cuánto de la etapa en curso ya pasó, en [0, 1]. Con recarga de a una bala es la
## etapa de **esta** bala, no del cargador entero.
func reload_progress() -> float:
	return state.reload_progress(NetworkTime.tick, _player.weapon_def())


## Cuánto dura la etapa en curso, en segundos. Lo necesita la animación para que
## un golpe seco dure lo mismo en un arma rápida que en una lenta.
func reload_stage_seconds() -> float:
	var def := _player.weapon_def()
	return WeaponState.stage_ticks(def, reload_from_empty()) * NetworkTime.ticktime


## Si la etapa en curso es la última. Solo significa algo en las armas que cargan
## de a una bala: es lo que hace que la escopeta bombee al final del sexto
## cartucho y no en cada uno.
func reload_last_stage() -> bool:
	var def := _player.weapon_def()
	if not def["reload_per_shell"]:
		return true

	return state.ammo() + 1 >= int(def["magazine_size"]) or state.reserve() == 1


## Si esta recarga arrancó con el cargador vacío. Es lo que decide si la animación
## monta el arma: una corredera o un cerrojo solo existen si quedó trabada.
##
## [b]No hace falta recordar nada, y por un motivo que vale la pena escribir.[/b]
## Una recarga completa no toca el cargador hasta que termina —entra todo de una
## vez, ver `WeaponState.advance`— y no se puede interrumpir disparando, así que
## mientras dura, la munición que se ve es la que había al empezar. Preguntar
## "¿está en cero?" ahora es lo mismo que preguntar "¿estaba en cero al arrancar?".
##
## Con recarga de a una bala la munición sí sube durante la recarga, pero ahí la
## variante no se usa: esas armas eligen coreografía por otra cosa (si es el último
## cartucho), y no tienen cerrojo que montar.
func reload_from_empty() -> bool:
	return state.ammo() <= 0


## Estado del arma equipada, para el HUD y el panel de debug.
func hud_state() -> Dictionary:
	var def := _player.weapon_def()
	var tick := NetworkTime.tick

	return {
		"name": def["name"],
		"ammo": state.ammo(),
		"reserve": state.reserve(),
		"melee": def["melee"],
		"bloom": bloom_degrees(),
		"bloom_max": float(def["bloom_max"]),
		"cone": cone_degrees(),
		"burst": _bloom.burst(),
		"magazine": int(def["magazine_size"]),
		"state": state.state,
		"reloading": state.state == WeaponState.RELOADING,
		"reload_progress": state.reload_progress(tick, def),
		# Para el panel de debug: cuál de las dos recargas está corriendo. Es el
		# número que hay que mirar para ajustar cuánto premia llegar cargado.
		"reload_stage_ticks": WeaponState.stage_ticks(def, reload_from_empty()),
		"reload_per_shell": def["reload_per_shell"],
		"reload_tactical": not reload_from_empty() and not def["reload_per_shell"]
			and int(def["reload_ticks_tactical"]) > 0,
		"cooldown_left": state.cooldown_left(tick, def),
		"cooldown_ticks": int(def["cooldown_ticks"]),
		"recoil": recoil_degrees(),
		"recoil_max": float(def["recoil_max"]),
	}


## Si el personaje se está moviendo lo suficiente como para que el cono lo note.
##
## Sale de la velocidad simulada, que es estado de rollback y por lo tanto la
## tienen todas las máquinas: no hace falta que viaje nada.
func _is_moving() -> bool:
	return _player.velocity.length() > move_speed_threshold


## Cuánto pesa el movimiento en el cono de este disparo, en [0, 1] y en escalones.
##
## Los escalones no son opcionales: ver `MOVE_STEPS` en weapon_bloom.gd. La
## velocidad es estado predicho y dos máquinas no tienen el mismo float para el
## mismo tick; redondeando, las dos caen en el mismo escalón y arman el mismo
## ángulo.
func _move_ratio() -> float:
	return Bloom.quantize_ratio(_player.velocity.length(), move_speed_reference)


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
	if _player.was_healing_at(get_fired_tick()):
		return false

	var claimed: Vector2 = (request_data["global_transform"] as Transform2D).origin
	var was_at := _player.position_at_tick(get_fired_tick())
	var barrel := float(_player.weapon_def()["muzzle_offset"])

	return claimed.distance_to(was_at) <= barrel + distance_threshold


## Cadencia, cargador y recarga. Corre en las dos puntas con el mismo criterio:
## en el cliente decide si vale la pena predecir, en el servidor decide si el
## disparo existe.
func _can_fire() -> bool:
	return state.can_fire(NetworkTime.tick, _player.weapon_def())


func _spawn() -> Node2D:
	var def := _player.weapon_def()
	var tick := get_fired_tick()

	# El retroceso con el que va a salir este disparo, leído **sin** acumularlo:
	# acá todavía no se sabe si el disparo va a existir —el servidor puede
	# rechazarlo unas líneas más abajo— y acumular un tiro que no ocurrió
	# correría el patrón del servidor respecto del cliente. La acumulación se
	# hace en `_after_fire`, que solo corre cuando el disparo se dio por bueno, y
	# devuelve exactamente este mismo número.
	var recoil := _recoil.next(tick, def)
	# Lo mismo para el cono, y por el mismo motivo: `next()` lee sin registrar, y
	# `_after_fire` devuelve este mismo número cuando el disparo se dio por bueno.
	var bloom := _bloom.next(tick, def, NetworkTime.ticktime, _move_ratio())

	return _make_projectile(def, tick, 0, recoil, bloom)


## Arma un proyectil del disparo hecho en [param tick].
##
## [param index] distingue los perdigones de un mismo tiro. Entra en el cálculo
## del desvío, así que cada uno sale con su ángulo propio — el mismo en todas las
## máquinas, porque el desvío se deriva del tick y del peer y no de un random.
func _make_projectile(def: Dictionary, tick: int, index: int, recoil: float, bloom: float) -> Bullet:
	var bullet: Bullet = BULLET_SCENE.instantiate()
	bullet.shooter = _player
	bullet.compensation_tick = _resolve_compensation_tick()

	# Se copian al proyectil en vez de consultarlas después: si el tirador cambia
	# de arma mientras la bala vuela, la bala tiene que seguir valiendo lo que
	# valía el arma con la que salió.
	bullet.damage = int(def["damage"])
	bullet.speed = def["bullet_speed"]
	bullet.max_range = def["bullet_range"]
	bullet.pellets = int(def["pellets"])
	bullet.explosion_radius = def["explosion_radius"]
	bullet.explosion_damage = int(def["explosion_damage"])
	if def["melee"]:
		bullet.melee_range = def["melee_range"]
		bullet.melee_arc = deg_to_rad(def["melee_arc_degrees"])

	bullet.flame_radius = def["flame_radius"]
	bullet.barrel = float(def["muzzle_offset"])

	# La dirección sale del historial del tick en que se apretó, no del aim
	# actual: el servidor resuelve este disparo varios ticks más tarde, y para
	# entonces el tirador ya cambió de dirección. Sin esto, un giro rápido justo al
	# disparar hace que servidor y cliente manden la bala a lados distintos, y
	# la reconciliación la rechaza.
	var aim := _player.aim_at_tick(tick)
	var peer := _player.input.get_multiplayer_authority()
	var angle := aim.angle() + Recoil.offset(tick, peer, index, aim, recoil, def, bloom)
	var direction := Vector2.RIGHT.rotated(angle)
	bullet.global_rotation = angle

	# El origen queda en la posición actual del arma, no en la histórica: se
	# probó sacarlo de position_at_tick() y los rechazos subieron de 2 a 65 por
	# corrida. distance_threshold ya está para tolerar esta diferencia.
	# Un golpe no sale de la punta del arma sino del cuerpo.
	bullet.global_position = (
		global_position if def["melee"]
		else _muzzle_origin(direction, float(def["muzzle_offset"]))
	)

	# La bala nace en la posición simulada —es la que vale para resolver
	# impactos— pero se **dibuja** con el mismo desfasaje que el tirador, así
	# sale del caño que el jugador está viendo y no de uno que está en otro lado.
	# Converge sola a su trayectoria real en los mismos ~200 ms.
	bullet.visual_offset = _player.visual_offset()

	_projectiles().add_child(bullet)
	return bullet


## Dónde nace la bala, sin dejar que el caño la meta del otro lado de una pared.
##
## El caño es largo (34 px la pistola, 46 el lanzacohetes) y el cuerpo mide 24 de
## centro a pies, así que apuntando hacia abajo parado sobre una plataforma la
## bala nacía **adentro** de la plataforma, o incluso del otro lado. Nacer adentro
## ya está cubierto por `hit_from_inside` en bullet.gd; esto además evita que se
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


## Todo lo que ocurre una vez que el disparo se dio por bueno.
##
## Corre en las tres puntas y siempre después de que el disparo existe: en el
## tirador al predecirlo, en el servidor al aceptarlo, y en los demás peers al
## recibirlo. Por eso es el único lugar honesto donde descontar munición y
## acumular retroceso — un disparo rechazado no llega hasta acá.
func _after_fire(projectile: Node2D) -> void:
	var def := _player.weapon_def()
	# El tick en que se disparó, no el actual. En el servidor son cosas
	# distintas: el pedido tarda un viaje en llegar, así que arrancar el
	# enfriamiento al recibirlo se lo corre un RTT entero y el tirador termina
	# con menos cadencia real cuanto peor sea su ping. En el cliente coinciden.
	var tick := get_fired_tick()

	state.note_fire(tick, def)
	fired.emit(def, tick)

	# Devuelve el retroceso de antes de este tiro, que es el que ya usó `_spawn()`
	# para el primer proyectil, y deja acumulado el de los que vengan.
	var recoil := _recoil.punch(tick, def)
	# El cono va por el mismo camino y en el mismo lugar: acá es donde el disparo
	# ya existe, así que es el único punto honesto donde abrirlo. La velocidad se
	# lee del mismo instante que en `_spawn()` —netfox llama a las dos cosas
	# seguidas, sin tick en el medio— así que los dos números coinciden.
	var bloom := _bloom.punch(tick, def, NetworkTime.ticktime, _move_ratio())

	# La bala nace en el pasado: en el tick del tirador si somos un peer que la
	# recibe replicada, o en el tick rebobinado si somos el servidor
	# compensando. Se la adelanta hasta el presente resolviendo cada tick
	# intermedio, así un impacto que ocurrió en ese hueco no se pierde.
	var start_tick: int = projectile.compensation_tick if multiplayer.is_server() else tick

	var shot := [projectile]
	shot.append_array(_spawn_pellets(def, projectile, tick, recoil, bloom))

	for bullet in shot:
		_catch_up(bullet, start_tick)


## Los perdigones que no son el proyectil que netfox sigue.
##
## Un solo disparo, un solo cargador descontado, un solo pedido al servidor: los
## demás perdigones **se derivan** del que ya viajó. No hace falta mandarlos
## porque su desvío sale del tick del disparo y del peer que disparó, así que
## todas las máquinas arman exactamente los mismos ocho. Es el mismo criterio que
## el alcance máximo, que tampoco se avisa por red.
##
## El nombre sale del id del disparo, que netfox generó una sola vez y mandó a
## todos, y no del nombre del nodo, que Godot puede renumerar distinto en cada
## máquina si ya hay otra bala con ese nombre. Sin eso, el aviso de despawn del
## servidor buscaría un nodo que en el cliente se llama de otra forma.
func _spawn_pellets(
	def: Dictionary, first: Node2D, tick: int, recoil: float, bloom: float
) -> Array:
	var pellets: Array = []
	var count := int(def["pellets"])
	if count <= 1:
		return pellets

	var id := _shot_id(first)
	for i in range(1, count):
		var bullet := _make_projectile(def, tick, i, recoil, bloom)
		# Se resuelven contra el mismo instante que el proyectil principal: son
		# el mismo disparo, y compensarlos por separado los haría pegar contra
		# mundos distintos.
		bullet.compensation_tick = first.compensation_tick
		bullet.name = "P%s_%d" % [id, i]
		pellets.append(bullet)

	if not id.is_empty():
		_extra_pellets.append({"id": id, "pellets": pellets, "tick": NetworkTime.tick})

	return pellets


## El id que netfox le puso a este disparo. Lo pega al final del nombre del nodo
## separado por un espacio (ver `NetworkWeapon._save_projectile`).
static func _shot_id(projectile: Node2D) -> String:
	var parts := String(projectile.name).split(" ")
	return parts[parts.size() - 1] if parts.size() > 1 else ""


## Libera los perdigones de un disparo que el servidor terminó rechazando.
##
## Solo pasa en la máquina del tirador, que es la única que predice: al llegar el
## decline, netfox libera el proyectil que seguía y lo saca de su registro, pero
## de los perdigones derivados no sabe nada y quedarían volando sin hacer daño.
##
## Se detecta por ausencia en el registro de netfox en vez de interceptar el RPC:
## meterse en el camino de `_decline_projectile` sería tocar el netcode para
## resolver un caso de limpieza, y esto no toca nada.
func _sweep_declined() -> void:
	var now := NetworkTime.tick
	var kept: Array[Dictionary] = []

	for group in _extra_pellets:
		var expired: bool = now - int(group["tick"]) > DECLINE_WATCH_TICKS
		if _weapon._projectiles.has(group["id"]):
			if not expired:
				kept.append(group)
			continue

		for pellet in group["pellets"]:
			if is_instance_valid(pellet):
				pellet.queue_free()

	_extra_pellets = kept


func _catch_up(projectile: Node2D, start_tick: int) -> void:
	for tick in range(start_tick, NetworkTime.tick):
		if projectile.is_queued_for_deletion():
			break
		projectile.simulate_tick(NetworkTime.ticktime, tick)


func _projectiles() -> Node:
	return get_tree().current_scene.get_node("Projectiles")


# ---------------------------------------------------------------------------
# Puesta al día del cargador
# ---------------------------------------------------------------------------

## El servidor le manda al dueño su munición autoritativa cada medio segundo.
##
## No es el canal por el que el cliente se entera de cuántas balas tiene —eso lo
## calcula solo, y por eso el contador responde sin esperar el viaje de ida y
## vuelta—. Es la red de contención para el único caso en que las dos cuentas se
## pueden separar: un disparo que el cliente predijo y el servidor rechazó por
## posición. Ahí el cliente descontó una bala que nunca existió y sin esto se
## quedaría con el cargador corrido para toda la partida.
func _push_sync(tick: int) -> void:
	if not multiplayer.is_server() or tick - _last_sync_tick < SYNC_TICKS:
		return

	_last_sync_tick = tick

	var owner_peer := _player.input.get_multiplayer_authority()
	# Un bot no tiene a quién avisarle, y un RPC a uno mismo no está permitido.
	if owner_peer <= 0 or owner_peer == multiplayer.get_unique_id():
		return

	# Y tampoco al que ya no está. `queue_free()` saca el nodo recién al final del
	# cuadro, así que entre que alguien se desconecta y su personaje desaparece
	# quedan ticks en los que este sincronizador todavía corre y le habla a un
	# peer que la capa de red ya no conoce: "Attempt to call RPC with unknown peer
	# ID". Es el mismo motivo por el que `human_count()` filtra los nodos en
	# liberación.
	if not multiplayer.get_peers().has(owner_peer):
		return

	var def := _player.weapon_def()
	_sync_weapon.rpc_id(
		owner_peer, state.slot, state.ammo(), state.state, state.last_event_tick,
		_recoil.amount_at(tick, def), tick,
		_bloom.amount_at(tick, def, NetworkTime.ticktime), _bloom.burst(), state.reserve()
	)


## [b]Solo se aplica si el servidor ya vio todo lo que hizo el cliente.[/b]
##
## El servidor va un viaje atrasado: su cargador refleja los disparos que le
## llegaron, no los que el cliente acaba de hacer. Aplicar ese número sin más
## haría que el contador saltara para atrás cada medio segundo en plena ráfaga,
## que es peor que estar corrido por una bala.
##
## Comparar el último evento de cada uno resuelve la pregunta de forma exacta y
## no por estimación de latencia: si los dos coinciden en cuál fue el último
## disparo o la última recarga, están hablando del mismo instante y cualquier
## diferencia de munición es real. Si no coinciden, el servidor todavía está
## atrasado y el mensaje se descarta; ya vendrá otro medio segundo después.
@rpc("authority", "reliable")
func _sync_weapon(
	slot: int, ammo: int, weapon_state: int, last_event: int,
	recoil: float, recoil_tick: int, bloom: float, burst: int, reserve: int
) -> void:
	if slot != state.slot or last_event != state.last_event_tick:
		return

	# [b]El retroceso también, y esto era un agujero.[/b] El acumulador vivía por
	# separado en cada punta y no se sincronizaba nunca: bastaba **un** disparo
	# que el servidor rechazara —el cliente lo acumula, el servidor no— para que
	# los dos quedaran corridos para siempre. A partir de ahí cada bala salía con
	# un ángulo distinto en cada máquina, y al llegar la reconciliación se veían
	# doblando en el aire. Con la SMG, que es la que más acumula, era constante.
	#
	# Se aplica en el mismo mensaje que la munición y con la misma condición: solo
	# cuando los dos coinciden en cuál fue el último evento, o sea cuando están
	# hablando del mismo instante.
	_recoil.adopt(recoil, recoil_tick)
	# El cono viaja en el mismo mensaje y con la misma condición, y por la misma
	# razón: es estado predicho y un solo disparo rechazado lo deja corrido para
	# siempre. Va también el contador de la ráfaga, porque de él dependen las balas
	# libres: sin eso, un cliente que perdió un tiro tendría una bala limpia de
	# regalo cada vez.
	_bloom.adopt(bloom, burst, recoil_tick)

	if ammo == state.ammo() and weapon_state == state.state and reserve == state.reserve():
		return

	# Cargador y reserva van siempre juntos: corregir uno solo inventaría balas.
	state.set_ammo(ammo)
	state.reserves[slot] = reserve
	state.state = weapon_state
	if weapon_state != WeaponState.RELOADING:
		state.reload_ends = WeaponState.NEVER
