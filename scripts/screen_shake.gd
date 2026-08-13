extends Resource
class_name ScreenShake
## Temblor de pantalla, como recurso.
##
## [b]Es un recurso y no código adentro de la explosión a propósito.[/b] El
## temblor lo van a pedir varias cosas distintas —el cohete hoy, una granada, un
## impacto cercano, un aterrizaje fuerte— y cada una necesita el suyo: no es lo
## mismo el golpe seco de un disparo que el retumbe de algo que estalla al lado.
## Guardado como `.tres`, cada efecto apunta al preset que le corresponde, se
## ajusta desde el Inspector sin recompilar, y dos efectos que quieran el mismo
## temblor comparten el archivo en vez de copiarse los números.
##
## Acá adentro no hay estado: es la **descripción** del temblor (cuánto, cuánto
## tiempo, con qué rapidez y hasta qué distancia se siente). Quien lo consume y lo
## va gastando es camera_shake.gd, que es el que tiene una cámara. Por eso el mismo
## recurso puede estar sonando en dos lugares a la vez sin pisarse.
##
## Es puramente visual y local: no viaja por red, no entra en la simulación y la
## partida se juega igual si esto falla. Por eso acá sí se puede usar azar de
## verdad, al revés que en el cono del arma (ver weapon_recoil.gd).

## Cuánto se corre la cámara en el pico, en píxeles.
##
## [b]Poco es mucho.[/b] Un temblor de 3 px ya se siente como un golpe; a 10 la
## pantalla se vuelve ilegible justo en el momento en que hay que reaccionar, que
## es el error clásico de este efecto.
@export_range(0.0, 32.0, 0.5) var amplitude: float = 3.0

## Cuánto dura, en segundos. Corto: es un golpe, no un terremoto.
@export_range(0.02, 2.0, 0.01) var duration: float = 0.28

## Oscilaciones por segundo. Alto se lee como un golpe seco, bajo como un vaivén.
@export_range(1.0, 60.0, 0.5) var frequency: float = 24.0

## A partir de qué distancia, en píxeles, ya no se siente nada.
##
## Sin esto, una explosión en la otra punta del mapa sacude la pantalla igual que
## una a los pies, y el temblor deja de informar dónde pasó algo.
@export_range(0.0, 4000.0, 10.0) var reach: float = 700.0

## Qué tan rápido cae con la distancia. 1 es lineal; más de 1 concentra el temblor
## alrededor del centro, que es lo que se parece a una onda de verdad.
@export_range(0.2, 4.0, 0.1) var falloff: float = 1.8


## Cuánto del temblor le toca a algo que está a [param distance] del centro, en
## [0, 1].
func strength_at(distance: float) -> float:
	if reach <= 0.0:
		return 1.0

	var near := clampf(1.0 - maxf(0.0, distance) / reach, 0.0, 1.0)
	return pow(near, falloff)


## Desplazamiento de la cámara a los [param elapsed] segundos de arrancar.
##
## [param phase] desfasa la oscilación para que dos temblores seguidos no arranquen
## sacudiendo para el mismo lado. Lo sortea quien lo reproduce.
##
## Las dos componentes van a frecuencias distintas y no en fase: con la misma, la
## pantalla se movería en diagonal como si la arrastraran, y lo que se busca es
## que vibre. La envolvente es cuadrática —cae más rápido al final— porque un
## temblor que se apaga lineal se siente como que el juego se quedó trabado.
func offset_at(elapsed: float, phase: float) -> Vector2:
	var left := clampf(1.0 - elapsed / maxf(0.001, duration), 0.0, 1.0)
	var envelope := left * left

	var t := elapsed * frequency * TAU
	return Vector2(
		sin(t + phase),
		sin(t * 0.79 + phase * 1.7 + 1.3)
	) * amplitude * envelope
