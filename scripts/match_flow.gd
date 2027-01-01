extends Node
class_name MatchFlow
## Ciclo de vida de una partida: espera, cuenta regresiva, juego y resultados.
##
## [b]Existe porque antes no había partidas, había un mundo.[/b] El servidor
## levantaba diez bots al arrancar y los dejaba jugando para siempre: conectarse
## dos semanas después era entrar a una partida en curso con marcadores de miles
## de bajas, sin principio ni final. Además de no ser un juego, era caro — la
## instancia quemaba CPU de a 60 ticks por segundo simulando a nadie, y es
## burstable, así que gastaba crédito para eso.
##
## El modelo es el de cualquier shooter con emparejamiento (Apex, Call of Duty):
## se pide partida, se junta gente en una sala, si no llega nadie más se rellena
## con bots, se juega **desde cero**, y al terminar hay un marcador final.
##
## [b]El plazo de cada fase viaja como un tick, no como un contador.[/b] El
## servidor anuncia "esta fase termina en el tick 45.120" una sola vez, y cada
## máquina deriva su propio reloj de [member _NetworkTime.tick], que ya está
## sincronizado. Mandar los segundos restantes cada tick sería tráfico constante
## para un número que todos pueden calcular solos, y encima parpadearía distinto
## en cada pantalla.

## Fases de la partida.
##
## En el servidor son estado autoritativo; en los clientes son una copia que
## llega por [method _announce]. No hay transiciones del lado del cliente: la
## única forma de cambiar de fase es que lo diga el servidor.
enum Phase {
	IDLE,       ## Nadie conectado. El servidor no simula a nadie: cero bots.
	LOBBY,      ## Hay gente esperando. Se juega en calentamiento, sin daño.
	COUNTDOWN,  ## Cuenta regresiva a la vista. Ya no arranca nadie más.
	LIVE,       ## Partida de verdad. Marcador desde cero.
	RESULTS,    ## Marcador final a la vista, y después todos a la sala.
}

const Config := preload("res://scripts/game_config.gd")

## Cuántos segundos dura cada fase de plazo fijo, y qué termina la partida.
##
## Son datos y no constantes por la misma razón que el balance de las armas: el
## ciclo de una partida se ajusta jugando, y recompilar para probar una espera de
## 15 segundos en vez de 20 obliga además a reenviarle el cliente al otro jugador
## (el chequeo de versión rechaza builds distintos). Ver [Config].
##
## [b]Ojo: estos valores los fija el servidor y nadie más.[/b] A diferencia de
## [Tuning], no viajan por red como parámetros: viajan ya resueltos, adentro del
## anuncio de fase. Un cliente con otro archivo no puede adelantar su cuenta
## regresiva.
var min_humans: int = 1
var lobby_wait_seconds: float = 45.0
var countdown_seconds: float = 5.0
var results_seconds: float = 12.0
var kill_limit: int = 30
var time_limit_seconds: float = 600.0

## Si alguien puede entrar con la partida ya empezada, y hasta cuándo.
##
## [b]Sin esto, un amigo que llega treinta segundos tarde espera diez minutos.[/b]
## Con un solo puerto y una sola partida por proceso no hay a dónde mandarlo, así
## que entra ocupando el lugar de un bot y con el marcador en cero, que es lo que
## hace Call of Duty. El corte del final existe para que nadie caiga adentro de
## una partida que está por terminar. Está en 0 desde que al terminar se vuelve a la
## sala: el que llega sobre la hora ya queda adentro para la siguiente.
var join_in_progress: bool = true
var join_cutoff_seconds: float = 0.0

## Fase actual y el tick en el que se termina. -1 quiere decir "sin plazo": es lo
## que corresponde a IDLE (espera indefinida) y a LIVE cuando no hay límite de
## tiempo configurado.
var phase: Phase = Phase.IDLE
var phase_end_tick: int = -1

## Número de partida. Sube en cada arranque.
##
## [b]No es decorativo: es cómo el cliente sabe que lo que ve es de otra partida.[/b]
## El marcador, la última muerte y el aviso de reaparición son estado que
## sobrevive al cambio de fase, y sin una marca que distinga una partida de la
## siguiente el HUD arrastra los números de la anterior durante los primeros
## cuadros. También sirve para leer el log: dos líneas con la misma cuenta de
## bajas y distinto serial no son la misma partida.
var serial: int = 0

## Cambió la fase. Lo usa el HUD; no hay lógica de juego colgada de acá.
signal phase_changed(to: Phase)

var _game: Node

## Se recalcula en cada arranque de partida, no en cada consulta: es el tope
## contra el que se compara una vez por tick.
var _time_limit_ticks: int = 0


func _ready() -> void:
	_game = get_parent()
	_load_config()

	# El reloj de la partida corre en ticks de red y no en segundos de cuadro:
	# headless corre a los cuadros que puede, y en la nube eso varía con la carga.
	# Un plazo medido en cuadros duraría distinto según cuánta CPU le tocó al
	# servidor ese minuto.
	NetworkTime.on_tick.connect(_on_tick)


func _load_config() -> void:
	var data := Config.section("match")
	min_humans = maxi(1, int(data.get("min_humans", min_humans)))
	lobby_wait_seconds = float(data.get("lobby_wait_seconds", lobby_wait_seconds))
	countdown_seconds = float(data.get("countdown_seconds", countdown_seconds))
	results_seconds = float(data.get("results_seconds", results_seconds))
	kill_limit = maxi(1, int(data.get("kill_limit", kill_limit)))
	time_limit_seconds = float(data.get("time_limit_seconds", time_limit_seconds))
	join_in_progress = bool(data.get("join_in_progress", join_in_progress))
	join_cutoff_seconds = float(data.get("join_cutoff_seconds", join_cutoff_seconds))


# ---------------------------------------------------------------------------
# Consultas. Las contestan por igual el servidor y los clientes, porque las dos
# puntas tienen la misma fase y el mismo plazo.
# ---------------------------------------------------------------------------

## Si la partida está corriendo de verdad. Es la pregunta que gobierna el daño,
## las bajas y la aparición de jetpacks.
func is_live() -> bool:
	return phase == Phase.LIVE


## Si un impacto tiene que hacer daño.
##
## [b]Se gatilla el daño y no el disparo, a propósito.[/b] En el calentamiento y
## en los resultados se puede disparar: el fogonazo, el retroceso y el sonido son
## la mitad de lo que hay para probar en una sala de espera, y bloquear el gatillo
## haría que el arma se sienta rota justo cuando el jugador la está conociendo. Lo
## que no puede pasar es que el marcador se mueva antes de que la partida empiece.
func damage_enabled() -> bool:
	return phase == Phase.LIVE


## Segundos que le quedan a la fase actual, o -1 si no tiene plazo.
##
## Sale de la diferencia de ticks contra el reloj compartido, así que las dos
## puntas dicen el mismo número sin que nadie lo mande.
func seconds_left() -> float:
	if phase_end_tick < 0:
		return -1.0

	return maxf(0.0, float(phase_end_tick - NetworkTime.tick) / maxf(1.0, NetworkTime.tickrate))


## Si este proceso está en una fase en la que el servidor tiene que rellenar con
## bots. En la sala de espera no hay bots: la sala existe para juntar personas, y
## un bot ahí adentro solo confunde sobre cuántas hay.
func wants_bots() -> bool:
	return phase == Phase.COUNTDOWN or phase == Phase.LIVE


## Si un peer que llega ahora puede entrar a esta partida.
func accepts_joins() -> bool:
	match phase:
		Phase.IDLE, Phase.LOBBY:
			return true
		Phase.COUNTDOWN:
			# Ya se está contando: entra igual. Lo que no se hace es volver atrás
			# a la sala de espera, que le robaría la partida a los que ya esperaron.
			return true
		Phase.LIVE:
			if not join_in_progress:
				return false
			var left := seconds_left()
			return left < 0.0 or left > join_cutoff_seconds
		_:
			# Mirando el marcador final: en segundos hay sala de nuevo.
			return true


## Si tiene sentido decir "listo": en la sala, y en el marcador final para la revancha.
func takes_ready() -> bool:
	return phase == Phase.LOBBY or phase == Phase.RESULTS


# ---------------------------------------------------------------------------
# Motor de la partida. Solo el servidor.
# ---------------------------------------------------------------------------

func _on_tick(_delta: float, tick: int) -> void:
	if not multiplayer.is_server():
		return

	var humans: int = _game.human_count()

	# Se quedó sin gente: se aborta lo que hubiera y se apaga. Vale para
	# cualquier fase, incluso RESULTS — un marcador final que nadie mira no tiene
	# por qué costar CPU.
	if humans <= 0:
		if phase != Phase.IDLE:
			_to_idle("se fue el último jugador")
		return

	match phase:
		Phase.IDLE:
			_to_lobby()

		Phase.LOBBY:
			# Se llenó de personas: no tiene sentido seguir esperando a nadie.
			if humans >= int(Tuning.match_size):
				_to_countdown("sala llena")
			elif waits_to_fill() != (phase_end_tick < 0):
				# Prendieron o apagaron los bots desde F1 con la sala abierta.
				_to_lobby()
			elif humans < _least_humans():
				pass
			elif _game.sala.everyone_ready():
				_to_countdown("todos listos")
			elif phase_end_tick >= 0 and tick >= phase_end_tick:
				_to_countdown("venció la espera")

		Phase.COUNTDOWN:
			if tick >= phase_end_tick:
				_to_live()

		Phase.LIVE:
			var leader := _top_kills()
			if leader >= kill_limit:
				_to_results("límite de bajas (%d)" % kill_limit)
			elif phase_end_tick >= 0 and tick >= phase_end_tick:
				_to_results("se acabó el tiempo")

		Phase.RESULTS:
			if tick >= phase_end_tick or _game.sala.everyone_ready():
				_back_to_lobby()


## Bajas del que va primero. Cuenta a los bots: un bot que llega al límite
## termina la partida igual que una persona, porque si no una partida de puros
## bots no terminaría nunca.
func _top_kills() -> int:
	var top := 0
	for player in _game.players_node().get_children():
		if player.is_queued_for_deletion():
			continue
		top = maxi(top, player.kills)

	return top


func _to_idle(why: String) -> void:
	# Se limpia el mapa entero: sin esto quedarían bots jugando solos, que es
	# exactamente el problema que este archivo vino a resolver.
	_game.clear_match_world()
	# Si se fueron con la partida empezada, esa partida ya fue: los próximos van al que sigue.
	if phase == Phase.LIVE or phase == Phase.RESULTS:
		_game.escenarios.advance()
	_game.sala.clear_ready()
	_set_phase(Phase.IDLE, -1)
	_game.report_match("Sin jugadores: partida cerrada (%s)" % why)


## Si la sala espera a llenarse, sin plazo.
##
## [b]Los bots son un relleno mientras no haya gente, no parte del plan.[/b] Con ellos, la
## sala espera un rato y completa lo que falta. Sin ellos no hay con qué completar: se
## espera a las personas. Alcanza con `fill_with_bots` en 0 para pasar de uno a otro.
func waits_to_fill() -> bool:
	return Tuning.fill_with_bots < 0.5


## Con cuántas personas puede arrancar una sala que no se llenó.
func _least_humans() -> int:
	return maxi(min_humans, 2 if waits_to_fill() else 1)


func _to_lobby() -> void:
	if waits_to_fill():
		_set_phase(Phase.LOBBY, -1)
		_game.report_match("Sala de espera: hasta que se llene")
		return

	_set_phase(Phase.LOBBY, _ticks_from_now(lobby_wait_seconds))
	_game.report_match("Sala de espera: %d s por si llega alguien más" % roundi(lobby_wait_seconds))


func _to_countdown(why: String) -> void:
	_set_phase(Phase.COUNTDOWN, _ticks_from_now(countdown_seconds))
	_game.report_match("Arranca en %d s (%s)" % [roundi(countdown_seconds), why])


## El único punto del programa en el que una partida empieza.
##
## El orden importa y no es intercambiable: primero se limpia el mundo (balas en
## vuelo, jetpacks tirados, bots de antes), después se resetea a las personas que
## quedaron, y recién entonces se anuncia la fase y se rellena con bots. Al revés,
## los bots nuevos nacerían dentro de la limpieza y el marcador se anunciaría con
## las bajas viejas todavía puestas.
func _to_live() -> void:
	serial += 1
	_game.begin_match()

	_time_limit_ticks = 0
	if time_limit_seconds > 0.0:
		_time_limit_ticks = NetworkTime.seconds_to_ticks(time_limit_seconds)

	_set_phase(
		Phase.LIVE,
		NetworkTime.tick + _time_limit_ticks if _time_limit_ticks > 0 else -1
	)
	_game.fill_with_bots()
	_game.escenarios.warm_next()
	_game.report_match("Partida #%d en juego: %d bajas o %d min" % [
		serial, kill_limit, roundi(time_limit_seconds / 60.0),
	])


func _to_results(why: String) -> void:
	_game.sala.clear_ready()
	_set_phase(Phase.RESULTS, _ticks_from_now(results_seconds))
	_game.report_match("Fin de la partida #%d: %s" % [serial, why])


## Termina el ciclo: todos vuelven a la sala, sin desconectarse.
##
## Los "listo" dados mirando el marcador se conservan: son la revancha, y si están todos la
## sala pasa de largo. Quien quedó colgado no ocupa el lugar para siempre porque la sala lo
## saca por inactividad. Ver [Sala].
func _back_to_lobby() -> void:
	_game.reset_people()
	_to_lobby()


## Olvida la partida en esta máquina, al dejar la sesión.
func forget() -> void:
	phase = Phase.IDLE
	phase_end_tick = -1
	phase_changed.emit(phase)


## Arranca la partida ya, sin sala de espera ni cuenta regresiva.
##
## [b]Existe para las comprobaciones headless y para probar a mano (`--directo`).[/b] Todas levantan una partida y
## esperan a que aparezcan los bots; con la espera puesta tardarían veinticinco
## segundos en llegar a lo que vinieron a probar, y peor: medirían el reloj de la
## máquina en vez de lo que dicen medir. Es el mismo recurso que ya usan para
## acortar el respawn (`_tuning().respawn_seconds = ESPERA`).
##
## No es un atajo para producción: el servidor dedicado tiene que esperar, porque
## esperar es lo que hace que dos personas caigan en la misma partida.
func start_now() -> void:
	if not multiplayer.is_server():
		return

	lobby_wait_seconds = 0.0
	countdown_seconds = 0.0


func _ticks_from_now(seconds: float) -> int:
	return NetworkTime.tick + maxi(1, NetworkTime.seconds_to_ticks(seconds))


func _set_phase(to: Phase, end_tick: int) -> void:
	phase = to
	phase_end_tick = end_tick
	_announce.rpc(int(to), end_tick, serial, kill_limit)
	phase_changed.emit(to)


## Le pone al día la fase a un peer que acaba de entrar.
##
## Va aparte del anuncio general porque el que llega tarde se perdió el cambio de
## fase: los RPC no se guardan. Sin esto, alguien que entra a mitad de partida ve
## el HUD de una sala de espera hasta que termine la partida.
func push_to_peer(peer_id: int) -> void:
	if not multiplayer.is_server():
		return

	_announce.rpc_id(peer_id, int(phase), phase_end_tick, serial, kill_limit)


@rpc("authority", "reliable")
func _announce(to: int, end_tick: int, match_serial: int, limit: int) -> void:
	phase = to as Phase
	phase_end_tick = end_tick
	serial = match_serial
	kill_limit = limit
	phase_changed.emit(phase)


# ---------------------------------------------------------------------------
# Texto para el HUD. Vive acá y no en el HUD porque las dos puntas —el cartel de
# la pantalla y el log del servidor dedicado— tienen que decir lo mismo.
# ---------------------------------------------------------------------------

func describe() -> String:
	match phase:
		Phase.IDLE:
			return "Esperando jugadores"
		Phase.LOBBY:
			return "Esperando jugadores" if phase_end_tick < 0 else "Esperando jugadores · %s" % clock()
		Phase.COUNTDOWN:
			return "Empieza en %d" % ceili(seconds_left())
		Phase.LIVE:
			if phase_end_tick < 0:
				return "%d bajas para ganar" % kill_limit
			return "%s · %d bajas" % [clock(), kill_limit]
		Phase.RESULTS:
			return "Fin de la partida · %d" % ceili(seconds_left())
		_:
			return ""


func clock() -> String:
	var left := seconds_left()
	if left < 0.0:
		return "--:--"

	return "%d:%02d" % [int(left) / 60, int(left) % 60]
