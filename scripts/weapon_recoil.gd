extends RefCounted
## Retroceso y dispersión: cuánto se aparta el disparo de donde el jugador está
## apuntando.
##
## [b]No toca el mouse ni el apuntado.[/b] El cursor no se mueve, el aim
## replicado no cambia y la mira sigue donde el jugador la puso. Lo único que
## esto produce es un ángulo que se le suma a la dirección del proyectil en el
## momento de crearlo. Esa separación es la que permite que el retroceso sea
## fuerte sin que se sienta como que el juego te arrebata el control.
##
## [b]Todo se calcula en función del tick del disparo, nunca de "ahora".[/b] El
## servidor resuelve el disparo varios ticks después que el cliente; cualquier
## cuenta que dependa del instante actual le daría a cada uno un ángulo distinto
## y la bala saldría para dos lados. Es exactamente el bug que ya está
## documentado en weapon.gd para `get_fired_tick()`, y se ve igual: la bala
## doblando en el aire cuando llega la corrección del servidor.

## Retroceso acumulado, en grados, tal como estaba en `_tick`.
var _amount: float = 0.0
var _tick: int = 0


## Retroceso vigente en [param tick], ya descontada la recuperación.
##
## La recuperación es lineal y por tick. Se eligió lineal y no exponencial para
## que el número sea legible al ajustarlo: "0.35" es "recupera 0,35 grados por
## tick", o sea 21 grados por segundo.
func amount_at(tick: int, def: Dictionary) -> float:
	var elapsed := maxi(0, tick - _tick)
	return maxf(0.0, _amount - float(def["recoil_recovery"]) * float(elapsed))


## Retroceso con el que saldría un disparo hecho en [param tick], sin registrarlo.
##
## Incluye la patada de ese mismo disparo: un tiro suelto ya sale con
## `recoil_kick` de desvío, no con cero. Es lo que pide el diseño y es la única
## forma de que se note en un arma de un solo tiro como el lanzacohetes — con el
## criterio contrario ("el primero siempre limpio"), el cohete dispararía siempre
## el primero y no tendría retroceso nunca.
##
## Existe aparte de [method punch] porque el proyectil se arma antes de saber si
## el disparo va a existir: el servidor todavía puede rechazarlo. Acumular un
## tiro que no ocurrió correría el patrón del servidor respecto del cliente.
func next(tick: int, def: Dictionary) -> float:
	return minf(float(def["recoil_max"]), amount_at(tick, def) + float(def["recoil_kick"]))


## Registra un disparo en [param tick] y devuelve su retroceso.
##
## Lo que separa a un arma de precisión de una de rociar no es el primer tiro
## sino el décimo: el desvío se acumula mientras se sostenga el gatillo y se
## recupera al soltarlo. Para que acumule de verdad hace falta que la patada le
## gane a la recuperación entre dos disparos, o sea
## `recoil_kick > recoil_recovery * cooldown_ticks`. Con la recuperación por
## encima de ese punto el arma dispara siempre con el mismo desvío y el jugador
## no tiene nada que administrar.
func punch(tick: int, def: Dictionary) -> float:
	_amount = next(tick, def)
	_tick = tick
	return _amount


## Toma el acumulado autoritativo del servidor.
##
## Existe porque el retroceso es estado predicho igual que la munición: se
## calcula en las dos puntas a partir de los mismos disparos, y alcanza con que
## una vea un disparo que la otra no —un tiro rechazado— para que queden corridos
## sin forma de volver a juntarse solos. Ver `Weapon._sync_weapon`.
func adopt(amount: float, tick: int) -> void:
	_amount = amount
	_tick = tick


## Vuelve a cero. Se llama al cambiar de arma y al reaparecer: el retroceso
## acumulado es del arma que se estaba usando, no del jugador.
func reset(tick: int = 0) -> void:
	_amount = 0.0
	_tick = tick


## Desvío total del proyectil [param index] de un disparo, en radianes.
##
## Suma tres cosas:
##   [b]retroceso vertical[/b]  levanta el caño respecto del lado al que mira el
##                              personaje. Es la parte que se acumula.
##   [b]retroceso horizontal[/b] una fracción del vertical, con signo al azar.
##                              Sin esto el patrón es una línea recta y se
##                              compensa bajando el mouse sin pensar.
##   [b]cono[/b]                imprecisión del arma más el [param bloom] que
##                              haya abierto el jugador disparando o moviéndose.
##                              Es lo que separa los perdigones de la escopeta y
##                              lo que castiga rociar (ver weapon_bloom.gd).
##
## El cono se pide en grados y sale de acá en radianes: los grados son para el
## Inspector y para el archivo de configuración, donde los ajusta una persona.
##
## [b]El azar es determinístico y sale del tick del disparo.[/b] Todas las
## máquinas calculan el mismo desvío para el mismo proyectil del mismo disparo
## sin mandarse nada, que es el mismo argumento por el que el alcance máximo
## tampoco viaja por red. Con un `randf_range()` —que es la forma habitual de
## abrir un cono de perdigones— los ocho saldrían para lados distintos en cada
## pantalla y el servidor resolvería impactos que el tirador nunca vio; [method
## _unit] es su equivalente reproducible, con la misma distribución uniforme en
## [-1, 1] y el mismo uso: `cono * unit` es exactamente `randf_range(-cono, cono)`.
static func offset(
	fired_tick: int, peer_id: int, index: int, aim: Vector2, recoil: float,
	def: Dictionary, bloom: float = 0.0
) -> float:
	# Un arma de precisión absoluta manda el proyectil exactamente a donde apunta
	# la mira, sin cono y sin desvío por retroceso. El caño **igual patea en
	# pantalla** (eso es `Weapon.visual_recoil`, que no pasa por acá): se ve el
	# culatazo y el cohete sale derecho, que es lo que se pidió para el
	# lanzacohetes y lo que hace que un tiro errado sea culpa del jugador.
	if def.get("pinpoint", false):
		return 0.0

	# Hacia dónde es "arriba" para este disparo. Apuntando a la derecha, subir el
	# caño es restar ángulo; apuntando a la izquierda, sumarlo. Sin este signo el
	# retroceso empujaría hacia abajo la mitad de las veces.
	var facing := -1.0 if aim.x >= 0.0 else 1.0

	var horizontal := recoil * float(def["recoil_horizontal"]) * _unit(fired_tick, peer_id, index, 1)
	var cone := (float(def["spread_degrees"]) + maxf(0.0, bloom)) * _unit(fired_tick, peer_id, index, 2)

	return deg_to_rad(facing * recoil + horizontal + cone)


## Ruido determinístico en [-1, 1]. Mismo generador entero que usa el bot
## errático de player_input.gd: reproducible entre corridas y entre máquinas, que
## es justo lo que un generador de punto flotante no garantiza.
static func _unit(fired_tick: int, peer_id: int, index: int, salt: int) -> float:
	var n := fired_tick * 73856093 + peer_id * 19349663 + index * 83492791 + salt * 2971215073
	n = (n << 13) ^ n
	var hashed := (n * (n * n * 15731 + 789221) + 1376312589) & 0x7fffffff
	return float(hashed % 2001) / 1000.0 - 1.0
