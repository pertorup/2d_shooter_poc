extends RefCounted
## Cargador, recarga y cadencia de un jugador, arma por arma.
##
## Es aritmética pura sobre ticks de red: no toca nodos, no consulta Input y no
## sabe que existe la red. Eso es a propósito y es lo que hace que corra idéntica
## en el cliente y en el servidor —que es la condición para que los dos lleguen a
## la misma munición sin mandarse nada— y lo que permite probarla headless en
## check_weapons.gd.
##
## [b]Todo se mide en ticks enteros, nunca en segundos.[/b] Un float de segundos
## acumulado tick a tick diverge entre dos máquinas; un entero de ticks no. Es la
## misma razón por la que la cadencia ya vivía en `cooldown_ticks`.

## Estados del arma. Firing es puramente cosmético —dura unos ticks después del
## disparo para que el HUD pueda mostrarlo— y no gobierna nada de la simulación:
## lo que impide disparar es la cadencia y la recarga, no este enum.
enum { IDLE, FIRING, RELOADING }

const FIRING_TICKS: int = 8

## Valor inicial de `fired_ticks`. Tiene que ser mucho más chico que cualquier
## cadencia para que el primer disparo de la partida salga sin esperar.
const NEVER: int = -100000

## Reserva que no se gasta.
const INFINITE: int = -1

## Cargador de cada arma del catálogo.
##
## Se guarda por arma y no uno solo porque cambiar de arma no puede rellenar el
## cargador: si no, alternar 1-2-1 sería una recarga instantánea y gratis.
var magazines: PackedInt32Array = PackedInt32Array()

## Balas fuera del cargador, por arma. [constant INFINITE] no se descuenta nunca.
var reserves: PackedInt32Array = PackedInt32Array()

## Último tick en que se disparó cada arma. También por arma, y por el mismo
## motivo: con un contador compartido, pasar al lanzacohetes y volver saltearía
## su cadencia de un segundo y medio.
var fired_ticks: PackedInt32Array = PackedInt32Array()

## Arma equipada. Es un índice del catálogo, igual que `Player.weapon_index`.
var slot: int = 0

var state: int = IDLE

## Tick en el que termina la etapa de recarga en curso. Solo significa algo
## mientras `state == RELOADING`. Con recarga bala por bala, es cuándo entra la
## próxima bala, no cuándo termina todo.
var reload_ends: int = NEVER

## Tick del último evento propio: un disparo o el arranque de una recarga.
##
## Existe para la puesta al día del servidor. El servidor va atrasado un viaje
## respecto del cliente, así que su munición no se puede comparar contra la del
## cliente sin más: solo cuando los dos coinciden en cuál fue el último evento
## están hablando del mismo instante. Ver `Weapon._sync_weapon`.
var last_event_tick: int = NEVER


## Ajusta el estado a un catálogo de [param count] armas, conservando lo que ya
## había. El catálogo puede cambiar de tamaño en vivo: el servidor lo manda al
## entrar y el panel de debug lo relee del archivo.
##
## Sin [param starting_reserves] las reservas son infinitas.
func configure(
	count: int, magazine_sizes: PackedInt32Array,
	starting_reserves: PackedInt32Array = PackedInt32Array()
) -> void:
	var previous := magazines.size()
	if previous == count:
		return

	magazines.resize(count)
	fired_ticks.resize(count)
	reserves.resize(count)

	# Las armas que aparecen arrancan con el cargador lleno; las que ya estaban
	# conservan el suyo.
	for i in range(previous, count):
		magazines[i] = magazine_sizes[i] if i < magazine_sizes.size() else 0
		fired_ticks[i] = NEVER
		reserves[i] = starting_reserves[i] if i < starting_reserves.size() else INFINITE

	slot = clampi(slot, 0, maxi(0, count - 1))


## Balas en el cargador del arma equipada.
func ammo() -> int:
	return magazines[slot] if slot >= 0 and slot < magazines.size() else 0


func set_ammo(value: int) -> void:
	if slot >= 0 and slot < magazines.size():
		magazines[slot] = maxi(0, value)


## Balas de reserva del arma equipada, o [constant INFINITE].
func reserve() -> int:
	return reserves[slot] if slot >= 0 and slot < reserves.size() else INFINITE


## Si no queda con qué tirar ni con qué recargar.
func spent(def: Dictionary) -> bool:
	return uses_ammo(def) and ammo() <= 0 and reserve() == 0


## Un arma sin cargador —las de mano— no gasta nada.
static func uses_ammo(def: Dictionary) -> bool:
	return int(def["magazine_size"]) > 0


## Todo como al empezar una partida.
func reset(magazine_sizes: PackedInt32Array, starting_reserves: PackedInt32Array) -> void:
	for i in magazines.size():
		magazines[i] = magazine_sizes[i] if i < magazine_sizes.size() else 0
		reserves[i] = starting_reserves[i] if i < starting_reserves.size() else INFINITE

	state = IDLE
	reload_ends = NEVER


## Entra un arma nueva: cargador lleno y [param bullets] de reserva.
func give_weapon(index: int, magazine: int, bullets: int) -> void:
	if index < 0 or index >= magazines.size():
		return

	magazines[index] = magazine
	if reserves[index] != INFINITE:
		reserves[index] = maxi(0, bullets)


## Suma balas a la reserva de un arma que ya se tiene, hasta [param limit].
func add_reserve(index: int, bullets: int, limit: int) -> void:
	if index < 0 or index >= reserves.size() or reserves[index] == INFINITE:
		return

	reserves[index] = mini(maxi(limit, reserves[index]), reserves[index] + bullets)


## Pasa hasta [param wanted] balas de la reserva al cargador.
func _load_rounds(wanted: int) -> void:
	var taken := wanted
	if reserve() != INFINITE:
		taken = mini(wanted, reserve())
		reserves[slot] -= taken

	set_ammo(ammo() + taken)


## Si una recarga en curso se puede cortar disparando.
##
## Solo las de bala por bala. La diferencia no es caprichosa: cargando de a una,
## cada bala queda **en la recámara apenas entra**, así que en cualquier momento
## hay un arma cargada en la mano y negarse a disparar sería absurdo. Una recarga
## completa, en cambio, es un cargador afuera: no hay nada que disparar hasta que
## termine.
##
## Es también lo que hace que la escopeta se juegue distinto — se rellena entre
## tiro y tiro, sin tener que elegir entre estar cargado o estar listo.
static func interruptible(def: Dictionary) -> bool:
	return def["reload_per_shell"]


## Cuántos ticks dura la etapa de recarga que arranca ahora.
##
## [b]Recargar con bala en recámara es más rápido que recargar en seco.[/b] Es la
## decisión táctica clásica del género y la razón por la que un jugador aprieta R
## cuando le quedan tres balas en vez de gastarlas: en seco hay que montar el arma
## y eso cuesta tiempo. `reload_ticks` es el caso en seco —el número que ya estaba
## balanceado— y `reload_ticks_tactical` es la rebaja por llegar cargado, así que
## esto no empeora ninguna arma respecto de antes: solo premia recargar temprano.
##
## En 0 no hay distinción y las dos tardan lo mismo. Las armas que cargan de a una
## bala la ignoran por completo: cada cartucho tarda lo que tarda, y no hay un
## cerrojo que montar una sola vez al final.
##
## [b]No hace falta recordar si estaba en seco al arrancar.[/b] Una recarga completa
## no toca el cargador hasta que termina —entra todo de una vez, ver [method
## advance]— y no se puede interrumpir disparando, así que mientras dura, la
## munición es la que había al empezar: preguntar "¿está en cero?" ahora es lo mismo
## que preguntar "¿estaba en cero al arrancar?". Por eso la duración se deriva en vez
## de guardarse, y por eso no hay un campo más que sincronizar entre cliente y
## servidor. (Una corrección del servidor que cambie la munición en medio de una
## recarga puede correr la barra de progreso; es dibujo, y la recarga termina en el
## tick que corresponde igual, porque el que manda es `reload_ends`.)
static func stage_ticks(def: Dictionary, empty: bool) -> int:
	var dry := maxi(1, int(def["reload_ticks"]))
	if def["reload_per_shell"]:
		return dry

	var tactical := int(def["reload_ticks_tactical"])
	return dry if empty or tactical <= 0 else maxi(1, tactical)


## Si el arma equipada puede disparar en [param tick].
##
## Recargando de a una se puede disparar mientras haya al menos una bala; con
## recarga completa no, hasta que termine. Lo demás es cadencia y cargador.
func can_fire(tick: int, def: Dictionary) -> bool:
	if state == RELOADING and not interruptible(def):
		return false

	if uses_ammo(def) and ammo() <= 0:
		return false

	return tick - _fired_tick() >= int(def["cooldown_ticks"])


## Descuenta la bala y arranca el enfriamiento. Se llama **después** de que el
## disparo se dio por bueno, nunca antes.
func note_fire(tick: int, def: Dictionary) -> void:
	# Disparar corta la recarga en el acto. Lo que ya entró se queda —cada bala se
	# acredita al entrar— así que cortar no pierde nada, y tener que esperar a que
	# terminara de llenarse para poder tirar es justo lo que se quiere evitar.
	# Soltando y volviendo a apretar R, sigue desde donde quedó.
	if state == RELOADING:
		reload_ends = NEVER

	if uses_ammo(def):
		set_ammo(ammo() - 1)
	_set_fired_tick(tick)
	state = FIRING
	last_event_tick = maxi(last_event_tick, tick)


## Pedido de recarga. Devuelve si arrancó algo.
##
## Cuatro casos que no hacen nada, y son intencionales:
##   - ya se está recargando (apretar R en loop no reinicia el temporizador);
##   - el cargador está lleno;
##   - no queda reserva;
##   - el arma no tiene cargador (magazine_size 0).
func request_reload(tick: int, def: Dictionary) -> bool:
	if state == RELOADING:
		return false

	var size := int(def["magazine_size"])
	if size <= 0 or ammo() >= size or reserve() == 0:
		return false

	state = RELOADING
	# La duración se decide acá, con la munición que hay **antes** de recargar: es
	# lo que distingue la recarga táctica de la que se hace en seco.
	reload_ends = tick + stage_ticks(def, ammo() <= 0)
	last_event_tick = maxi(last_event_tick, tick)
	return true


## Avanza el estado hasta [param tick]. Se llama una vez por tick de red, en
## todas las máquinas.
##
## El bucle no es decorativo: si un cliente se cuelga un cuarto de segundo, al
## volver tiene que meter las balas que le correspondían en ese hueco y no una
## sola, o su cargador queda distinto del que lleva el servidor.
func advance(tick: int, def: Dictionary) -> void:
	if state == FIRING and tick - _fired_tick() >= FIRING_TICKS:
		state = IDLE

	if state != RELOADING:
		return

	var size := int(def["magazine_size"])
	var per_shell: bool = def["reload_per_shell"]
	var step := stage_ticks(def, ammo() <= 0)

	while state == RELOADING and tick >= reload_ends:
		if per_shell:
			# Bala por bala: entra una y, si falta, se agenda la siguiente. Es lo
			# que permite cortar la recarga a la mitad y quedarse con lo cargado.
			_load_rounds(mini(1, size - ammo()))
			if ammo() >= size or reserve() == 0:
				state = IDLE
				reload_ends = NEVER
			else:
				reload_ends += step
		else:
			_load_rounds(maxi(0, size - ammo()))
			state = IDLE
			reload_ends = NEVER


## Deja lista el arma de quien reaparece, y llenos **solo** los cargadores de reserva
## infinita. Nadie vuelve sin poder defenderse, pero morir no puede ser una forma de
## conseguir munición: lo que había en las demás es lo que hay.
func refill(magazine_sizes: PackedInt32Array) -> void:
	for i in magazines.size():
		if reserves[i] == INFINITE:
			magazines[i] = magazine_sizes[i] if i < magazine_sizes.size() else 0

	state = IDLE
	reload_ends = NEVER


## Cambia de arma. Cancela la recarga en curso a propósito.
##
## Lo cargado hasta acá se conserva: con recarga bala por bala cada bala se
## acredita apenas entra, así que cambiar de arma con la escopeta a media
## recarga deja las que ya habían entrado. Con recarga completa se pierde el
## progreso, que es lo mismo que hace cualquier shooter.
func select(new_slot: int, tick: int) -> void:
	if new_slot == slot:
		return

	cancel_reload()
	slot = new_slot
	last_event_tick = maxi(last_event_tick, tick)


## Corta la recarga en curso. Las balas que ya entraron, quedan.
func cancel_reload() -> void:
	if state == RELOADING:
		state = IDLE
		reload_ends = NEVER


## Fracción de la etapa de recarga que ya pasó, en [0, 1]. Para la barra del HUD.
func reload_progress(tick: int, def: Dictionary) -> float:
	if state != RELOADING:
		return 0.0

	# Contra la duración de **esta** etapa y no contra `reload_ticks`: con una
	# recarga táctica, medir contra la de en seco daría una barra que arranca por la
	# mitad y una animación que llega tarde a su último golpe.
	var step := maxf(1.0, float(stage_ticks(def, ammo() <= 0)))
	return clampf(1.0 - float(reload_ends - tick) / step, 0.0, 1.0)


## Ticks que faltan para poder volver a disparar. Solo para el panel de debug.
func cooldown_left(tick: int, def: Dictionary) -> int:
	return maxi(0, int(def["cooldown_ticks"]) - (tick - _fired_tick()))


func _fired_tick() -> int:
	return fired_ticks[slot] if slot >= 0 and slot < fired_ticks.size() else NEVER


func _set_fired_tick(tick: int) -> void:
	if slot >= 0 and slot < fired_ticks.size():
		fired_ticks[slot] = tick
