extends RefCounted
class_name Netcode
## Las tres palancas de red que se pueden mover sin recompilar.
##
## [b]Existe porque el proyecto tiene una regla y no tenía la herramienta.[/b] La
## regla es "medir antes y después, siempre": varias hipótesis que sonaban
## sólidas resultaron falsas al medirlas, y una dio "69% de mejora" en una corrida
## y nada al repetirla. Pero medir estas tres cosas requería recompilar, exportar
## servidor y cliente, reiniciar el servicio y **reenviarle el build al otro
## jugador** —porque el chequeo de versión rechaza clientes distintos—. Con ese
## costo por medición, no se mide.
##
## Estas tres no tocan el protocolo: no cambian qué se manda ni cómo se
## interpreta, solo cuánto y cuándo. Un cliente con la bandera puesta y otro sin
## ella siguen jugando la misma partida. Por eso pueden ir en la línea de
## comandos y no en `game_config.json`: son instrumentos de medición, no ajustes
## del juego.
##
## Se leen una sola vez y se cachean: las consultan cosas que corren por cuadro y
## `get_cmdline_user_args()` construye un arreglo entero en cada llamada.

## Cuántos ticks atrás se dibuja el mundo.
##
## [b]Es el buffer de interpolación que ARQUITECTURA.md anota como "no hecho", y
## netfox ya lo trae.[/b] Con 0 —el valor de fábrica— los personajes ajenos y los
## bots no se dibujan desde estado confirmado: se **extrapolan** hacia adelante
## con el último input conocido, y cada vez que el bot cambia de rumbo sin avisar,
## la posición inventada la desmiente el estado del servidor. Eso es "el bot
## aparece en otro lado".
##
## Dibujando 2 o 3 ticks atrás (33-50 ms) el estado del servidor tiene tiempo de
## llegar antes de que haga falta, y la mayoría de esas extrapolaciones pasan a
## ser interpolación entre estados confirmados.
##
## [b]El costo hay que mirarlo de frente:[/b] netfox aplica el retraso a **todo**,
## incluido el personaje propio, así que son 33-50 ms de latencia visual sobre el
## propio input. En un shooter eso se siente. Por eso es una medición y no un
## valor nuevo por defecto: hay que jugar las dos y decidir cuál molesta menos.
##
##   PlatformerTest.exe -- --client <ip> --display-offset 2
const DISPLAY_OFFSET_FLAG: String = "--display-offset"

## Cuántas copias de ticks pasados viaja cada paquete de input.
##
## El proyecto lo tiene en 10 contra el 3 de fábrica, y CONTEXTO.md ya lo anota
## como puesto "sin evidencia de que ayude". Multiplica por diez el tamaño de cada
## paquete de subida. No profundiza el rollback en condiciones normales —el
## decodificador solo marca como nuevo lo que no tenía— pero sí es lo que decide
## cuántos ticks se pueden recuperar de una pérdida.
##
##   PlatformerTest.exe -- --client <ip> --input-redundancy 3
const INPUT_REDUNDANCY_FLAG: String = "--input-redundancy"

## Apaga la difusión del input de cada personaje a todos los peers.
##
## [b]Es la palanca de ancho de banda más grande del proyecto, y la propia netfox
## la recomienda:[/b] "Turning this off is recommended to save bandwidth and
## reduce cheating risks". Con la difusión encendida —que es el valor de fábrica—
## cada cliente manda su input **una vez por cada otro peer**, relayado por el
## servidor, y el servidor manda además el input de cada bot a cada cliente. Con
## el cupo en 6 y la redundancia en 10, eso es el mismo paquete de input
## multiplicado por cincuenta.
##
## [b]Lo que se pierde es real:[/b] sin el input ajeno, el cliente no puede
## extrapolar a los demás y los muestra desde el último estado confirmado, sin
## inventar. Va de la mano de `--display-offset`: apagar la difusión sin dar un
## poco de retraso deja a los rivales avanzando sin input y corrigiendo de golpe.
## La pareja que usa la industria es exactamente esa — entidades remotas
## interpoladas desde estado confirmado, con retraso.
##
##   PlatformerTest.exe -- --client <ip> --sin-input-broadcast --display-offset 2
const NO_INPUT_BROADCAST_FLAG: String = "--sin-input-broadcast"

static var _display_offset: int = -1
static var _input_redundancy: int = -1
static var _input_broadcast: int = -1


## Aplica lo que se pueda aplicar globalmente. Se llama una vez, antes de que
## exista ningún personaje.
##
## [b]Escribe variables privadas de netfox a propósito.[/b] `NetworkRollback`
## expone las dos como solo lectura y las lee de los ajustes del proyecto al
## cargar el autoload, o sea antes de que este juego pueda opinar. Cambiar el
## ajuste del proyecto sirve para elegir un valor; no sirve para comparar dos en
## la misma tarde contra el mismo servidor, que es para lo que existe esto.
static func apply_cmdline() -> void:
	var offset := _int_flag(DISPLAY_OFFSET_FLAG)
	if offset >= 0:
		NetworkRollback._display_offset = offset
		print("[net] display_offset = %d ticks" % offset)

	var redundancy := _int_flag(INPUT_REDUNDANCY_FLAG)
	if redundancy >= 1:
		NetworkRollback._input_redundancy = redundancy
		print("[net] input_redundancy = %d" % redundancy)

	if not input_broadcast():
		print("[net] difusión de input apagada")


## Si el input de cada personaje se le manda a todos los peers o solo al servidor.
## Lo consulta cada personaje al configurar su sincronizador.
static func input_broadcast() -> bool:
	if _input_broadcast < 0:
		_input_broadcast = 0 if OS.get_cmdline_user_args().has(NO_INPUT_BROADCAST_FLAG) else 1

	return _input_broadcast == 1


## Valor entero de una bandera, o -1 si no está. Devuelve -1 también si viene sin
## número: media bandera es un error de tipeo, y aplicar un 0 silencioso ahí sería
## medir otra cosa sin enterarse.
static func _int_flag(flag: String) -> int:
	var args := OS.get_cmdline_user_args()
	var idx := args.find(flag)
	if idx == -1 or idx + 1 >= args.size() or not args[idx + 1].is_valid_int():
		return -1

	return args[idx + 1].to_int()
