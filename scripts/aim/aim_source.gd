class_name AimSource
extends RefCounted
## De dónde sale el pedido de apuntado.
##
## Hay dos clases de origen, y cada uno declara cuál es:
##
##   [b]relativo[/b]  pide girar la mira, y [AimComponent] la gira con topes. Es lo
##                    que corresponde a un dispositivo que no tiene una dirección
##                    propia: una tecla, un stick, el mouse usado como barrido.
##                    Contesta por [method read].
##   [b]absoluto[/b]  ya sabe hacia dónde hay que apuntar y lo dice derecho, sin
##                    topes ni velocidad. Es el puntero del mouse: la dirección es
##                    dónde está el cursor, y qué tan rápido se llegue ahí es asunto
##                    de la mano del jugador. Contesta por [method read_direction].
##
## Un origen relativo devuelve las dos cosas que describen el apuntado, sin
## interpretarlas:
##
##   [b]x[/b]  hacia qué lado mirar. Vale el signo; el cero significa
##             "no cambiar de lado".
##   [b]y[/b]  cuánto girar la mira. En qué unidad lo dice lo declara el propio
##             origen con [method turn_in_degrees].
##
## La única responsabilidad de un origen es leer un dispositivo. Quién convierte
## eso en un ángulo, con qué topes y hacia qué lado es [AimComponent], y por eso
## cambiar el dispositivo no puede cambiar el comportamiento del apuntado.


## Pedido de este instante, para un origen relativo. Se llama una vez por tick de
## red, nunca desde la simulación.
func read() -> Vector2:
	return Vector2.ZERO


## Si este origen dice la dirección en vez de pedir un giro.
##
## Separar las dos clases en dos métodos, en vez de que [method read] signifique
## una cosa distinta según un flag, es lo que permite que las dos convivan sin que
## haya que leer el resto del archivo para saber qué devuelve qué.
func is_absolute() -> bool:
	return false


## Hacia dónde apuntar, si [method is_absolute] devolvió true. No hace falta que
## sea unitario. Un vector cero significa "no sé", y el apuntado se queda como
## estaba.
func read_direction() -> Vector2:
	return Vector2.ZERO


## Qué unidad usa la componente y de [method read].
##
##   [code]false[/code]  fracción de la velocidad nominal: -1 es "girar para allá
##                       lo más rápido que se pueda". Es lo que corresponde a un
##                       dispositivo que se sostiene, como una tecla o un stick:
##                       mientras esté apretado, la mira barre.
##   [code]true[/code]   grados a girar en este tick, ya resueltos. Es lo que
##                       corresponde a un dispositivo que se mueve, como el mouse:
##                       lo que se movió es lo que giró, y la velocidad nominal no
##                       tiene nada que ver.
func turn_in_degrees() -> bool:
	return false


## Si este origen necesita ver los eventos de entrada además del estado.
##
## Un movimiento de mouse solo existe como evento: preguntarle a Input dónde está
## el cursor no dice cuánto se movió, y con el cursor capturado ni siquiera hay
## una posición que consultar. [AimComponent] solo se suscribe a los eventos si
## alguien los pide.
func needs_events() -> bool:
	return false


## Evento crudo, si [method needs_events] devolvió true. No hay que consumirlo:
## esto observa, no captura.
func handle_event(_event: InputEvent) -> void:
	pass
