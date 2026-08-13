extends RefCounted
## Bloom: cuánto se abre el cono del arma por disparar, por moverse y por
## sostener el gatillo.
##
## [b]Es el hermano de weapon_recoil.gd y hace algo distinto.[/b] El retroceso
## levanta el caño de forma **dirigida** —se puede compensar bajando la mira— y el
## bloom abre el cono de forma **aleatoria**: no se compensa, se administra
## soltando el gatillo o dejando de correr. Las dos cosas se suman en el ángulo
## final del proyectil (ver `WeaponRecoil.offset` en weapon_recoil.gd), pero se acumulan y se
## recuperan por separado porque son dos decisiones distintas del jugador.
##
## Igual que el retroceso, esto es aritmética pura sobre ticks enteros: no toca
## nodos, no consulta Input y no sabe que existe la red. Es lo que hace que corra
## idéntico en el cliente y en el servidor —condición para que las dos puntas
## saquen el mismo ángulo sin mandarse nada— y lo que permite probarlo headless en
## check_weapons.gd.
##
## [b]La recuperación es exponencial y va en grados por segundo.[/b] El retroceso
## es lineal por tick a propósito (ahí "0,35" se lee como grados por tick), pero
## el bloom tiene que sentirse como que el arma se **asienta**: rápido al
## principio, cada vez más lento. La forma por tick es
## `current = lerp(current, 0.0, 1.0 - exp(-recovery * dt))`, y acá se evalúa su
## forma cerrada —`amount * exp(-recovery * segundos)`— que da exactamente lo
## mismo aplicada N veces y encima es independiente de cuántos ticks se hayan
## juntado en el medio. Un cliente que se cuelga un cuarto de segundo recupera lo
## que le corresponde de una, sin quedar con el cono corrido respecto del
## servidor.

## Igual que en [WeaponState]: mucho más chico que cualquier cadencia, para que el
## primer disparo de la partida no arrastre estado de nada.
const NEVER: int = -100000

## Por debajo de esto el cono no se distingue de cero y se lo apoya en cero, así
## `is_zero_approx` sirve para preguntar si el arma está asentada.
const EPSILON: float = 0.0005

## Bloom acumulado, en grados, tal como estaba en `_tick`.
var _amount: float = 0.0
var _tick: int = 0

## Disparos consecutivos de la ráfaga en curso. Es lo que hace que las primeras
## balas salgan limpias y las siguientes no.
var _burst: int = 0

## Último disparo registrado. De acá sale tanto el corte de la ráfaga como el
## reset de primer disparo.
var _last_shot_tick: int = NEVER


## Bloom vigente en [param tick], ya descontada la recuperación.
##
## [param ticktime] son los segundos que dura un tick de red. Se pasa desde
## afuera y no se lee de NetworkTime para que esto siga siendo aritmética pura.
func amount_at(tick: int, def: Dictionary, ticktime: float) -> float:
	var elapsed := maxi(0, tick - _tick)
	if elapsed == 0 or _amount <= EPSILON:
		return maxf(0.0, _amount)

	var recovery := float(def["bloom_recovery"])
	if recovery <= 0.0:
		return _amount

	var settled: float = _amount * exp(-recovery * float(elapsed) * ticktime)
	return 0.0 if settled < EPSILON else settled


## Grados que suma el movimiento a **este** disparo.
##
## No se acumula ni se recupera: es inmediato y se va apenas el jugador frena, que
## es exactamente lo que se pidió. El techo es el propio `bloom_move` del arma,
## porque [param move_ratio] ya viene acotado a [0, 1].
static func move_bloom(def: Dictionary, move_ratio: float) -> float:
	return float(def["bloom_move"]) * clampf(move_ratio, 0.0, 1.0)


## Cono con el que saldría un disparo hecho en [param tick], sin registrarlo.
##
## Existe aparte de [method punch] por el mismo motivo que en el retroceso: el
## proyectil se arma antes de saber si el disparo va a existir —el servidor
## todavía puede rechazarlo— y acumular un tiro que no ocurrió correría el cono
## del servidor respecto del cliente.
##
## [b]No incluye la patada de este disparo[/b], al revés que el retroceso. Y no es
## un descuido: el primer tiro de una ráfaga tiene que salir por donde apunta la
## mira. Lo que abre el cono es el tiro **anterior**.
func next(tick: int, def: Dictionary, ticktime: float, move_ratio: float) -> float:
	var accumulated := minf(float(def["bloom_max"]), amount_at(tick, def, ticktime))
	return accumulated + move_bloom(def, move_ratio)


## Registra un disparo en [param tick] y devuelve el cono con el que salió.
##
## Devuelve exactamente lo mismo que [method next] para el mismo tick: es el
## número que ya usó `_spawn()` para armar el proyectil, y separarlos sería el bug
## de la bala que dobla en el aire (ver la cabecera de weapon.gd).
func punch(tick: int, def: Dictionary, ticktime: float, move_ratio: float) -> float:
	var shot := next(tick, def, ticktime, move_ratio)

	# Las primeras balas de la ráfaga no abren el cono. Es lo que le da a un arma
	# automática una ventana de precisión al toque —tap firing— y lo que hace que
	# rociar tenga un costo en vez de ser siempre la mejor opción.
	var free := int(def["bloom_free_shots"])
	var grow := 0.0 if _burst < free else float(def["bloom_per_shot"])

	_amount = minf(float(def["bloom_max"]), amount_at(tick, def, ticktime) + grow)
	_tick = tick
	_burst += 1
	_last_shot_tick = tick

	return shot


## Lo que hay que llamar una vez por tick de red, en todas las máquinas.
##
## Hace las dos cosas que dependen del paso del tiempo y no de un disparo:
##
##   [b]corte de la ráfaga[/b]   tras `burst_reset_ticks` sin disparar, el
##                               contador de consecutivos vuelve a cero y las
##                               balas libres se recuperan. Sostener un arma
##                               automática no lo dispara nunca porque los tiros
##                               llegan más seguido que ese corte; soltar el
##                               gatillo, sí. Con una semiautomática es lo que
##                               hace que spamear clicks penalice y una pausa
##                               breve limpie.
##   [b]primer disparo preciso[/b] quieto y sin disparar hace
##                               `quiet_ticks`, el cono vuelve a cero de golpe.
##                               No es lo mismo que la recuperación exponencial,
##                               que se acerca a cero sin llegar nunca: esto
##                               garantiza que el tiro de apertura salga clavado.
##
## [param moving] lo decide quien llama comparando la velocidad del personaje
## contra su umbral: acá adentro no se sabe qué es "quieto".
func settle(tick: int, def: Dictionary, ticktime: float, moving: bool, quiet_ticks: int) -> void:
	var idle := tick - _last_shot_tick

	if _burst > 0 and idle >= int(def["burst_reset_ticks"]):
		_burst = 0

	if not moving and idle >= quiet_ticks:
		_amount = 0.0
		_tick = tick
		return

	# Se reancla el acumulado al tick actual en vez de dejarlo viejo: así
	# `amount_at` no tiene que recalcular una exponencial sobre un `elapsed` que
	# crece sin techo, y el número que se muestra en el HUD es el de ahora.
	_amount = amount_at(tick, def, ticktime)
	_tick = tick


## Toma el estado autoritativo del servidor.
##
## El bloom es estado predicho igual que la munición y el retroceso: se calcula en
## las dos puntas a partir de los mismos disparos, y alcanza con que una vea un
## tiro que la otra no —uno rechazado— para que queden corridas sin forma de
## volver a juntarse solas. Ver `Weapon._sync_weapon`.
func adopt(amount: float, burst: int, tick: int) -> void:
	_amount = amount
	_burst = burst
	_tick = tick


## Vuelve a cero. Se llama al cambiar de arma y al reaparecer: el cono abierto es
## del arma que se estaba usando, no del jugador.
func reset(tick: int = 0) -> void:
	_amount = 0.0
	_tick = tick
	_burst = 0
	_last_shot_tick = NEVER


## Disparos consecutivos de la ráfaga en curso. Para el HUD y para el sync.
func burst() -> int:
	return _burst


## Cuánto pesa el movimiento, en pasos discretos.
##
## [b]Se cuantiza a propósito.[/b] La velocidad es estado predicho: el cliente, el
## servidor y un tercer peer que mira nunca tienen exactamente el mismo float para
## el mismo tick. Si el cono saliera de esa velocidad cruda, cada máquina armaría
## un ángulo apenas distinto para la misma bala y en las pantallas de los demás se
## vería doblando —el mismo síntoma que ya está documentado en weapon.gd—.
## Redondeando a octavos, dos velocidades que difieren en unos pocos px/s caen en
## el mismo escalón y las tres máquinas coinciden.
const MOVE_STEPS: float = 8.0


static func quantize_ratio(speed: float, reference: float) -> float:
	if reference <= 0.0:
		return 0.0

	var ratio := clampf(speed / reference, 0.0, 1.0)
	return roundf(ratio * MOVE_STEPS) / MOVE_STEPS
