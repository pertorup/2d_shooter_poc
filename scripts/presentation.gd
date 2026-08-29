extends RefCounted
class_name Presentation
## Si este proceso le muestra el juego a alguien.
##
## [b]Es una sola pregunta y estaba contestada en cinco lugares, mal.[/b] Nueve
## guardias distintas preguntaban `DisplayServer.get_name() == "headless"`, que
## responde "¿hay pantalla?" y no "¿hay alguien mirando?". Son cosas distintas: un
## servidor dedicado arrancado sin `--headless` **tiene** pantalla y no tiene a
## nadie, así que pasaba todas esas guardias y se ponía a dibujar poses, tirar
## casquillos, resolver rayos de pisada y crear nodos de audio para los seis
## jugadores de la partida. En una VM de un núcleo eso es la diferencia entre
## llegar a los 60 ticks y no llegar.
##
## Y no es un caso hipotético: es el que hay en producción. El comando documentado
## para la nube lleva `--headless`, pero eso vive en un archivo de systemd en el
## servidor —fuera de este repo, fuera del control de versiones y fuera de todo
## chequeo—. Un juego no puede depender de que una bandera esté puesta en un
## archivo que nadie mira: `--dedicated` ya dice todo lo que hay que saber.
##
## [b]Se pregunta al entorno y no a un estado del juego a propósito.[/b] Esto lo
## consultan scripts que corren antes, después y fuera de `Game` —el banco de
## sonido es estático, el rig se inicializa solo— así que no puede depender de que
## alguien haya seteado una variable primero. La línea de comandos es la misma en
## el primer cuadro que en el último.

## Bandera del servidor dedicado, la misma que lee `Game._handle_cmdline`.
const DEDICATED_FLAG: String = "--dedicated"

## Bandera que apaga los efectos agregados en la capa de sonido y recarga: el
## audio entero, las pisadas, la animación de recarga, el cargador que cae y el
## temblor de los golpes. Todo lo demás —fogonazo, casquillo, explosión, pose de
## carrera— sigue igual.
##
## [b]Existe para poder contestar "¿es esto?" en una sola prueba y sin recompilar.[/b]
## Cuando algo se rompe en red después de un deploy, lo más caro es no saber en qué
## mitad buscar: bisecar en producción son dos exportaciones y dos reinicios del
## servicio, y el cliente tiene que coincidir con el servidor. Con esto, el mismo
## binario corre con y sin la capa nueva y la diferencia contesta la pregunta:
##
##   PlatformerTest.exe -- --client <ip> --sin-efectos
##
## Es una bandera de diagnóstico, no una opción del juego, y por eso no está en
## `game_config.json`: no hay un caso en el que alguien quiera jugar así.
const NO_EXTRAS_FLAG: String = "--sin-efectos"

## -1 mientras no se averiguó, 0 no presenta, 1 presenta.
##
## Se cachea porque lo preguntan cosas que corren por disparo y por cuadro, y las
## dos consultas de abajo construyen objetos nuevos cada vez: `get_name()` devuelve
## un String y `get_cmdline_user_args()` un arreglo entero.
static var _enabled: int = -1


## Si hay que dibujar y hacer sonar cosas.
static func enabled() -> bool:
	if _enabled < 0:
		_enabled = 0 if _is_silent_process() else 1

	return _enabled == 1


## Si además de presentar hay que hacer lo que agregó la capa de sonido y recarga.
##
## Se pregunta aparte de [method enabled] porque son dos cosas distintas: un
## servidor dedicado no presenta **nada**, y un cliente con `--sin-efectos` presenta
## todo lo de antes y nada de lo nuevo.
static func extras() -> bool:
	if _extras < 0:
		_extras = 0 if not enabled() or OS.get_cmdline_user_args().has(NO_EXTRAS_FLAG) else 1

	return _extras == 1


static var _extras: int = -1


static func _is_silent_process() -> bool:
	if DisplayServer.get_name() == "headless":
		return true

	return OS.get_cmdline_user_args().has(DEDICATED_FLAG)
