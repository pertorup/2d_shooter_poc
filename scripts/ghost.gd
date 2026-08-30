extends Node2D
## La última posición conocida de alguien que se perdió de vista.
##
## [b]No es el personaje apagándose: es una marca de dónde estaba.[/b] La
## diferencia importa. Un rival que se desvanece mientras sigue caminando dice una
## mentira —esa no es su posición, es la que tendría si no se hubiera escondido— y
## el jugador le apunta. Esto se queda quieto donde lo viste por última vez, que es
## exactamente la información que tenés y ni un píxel más.
##
## Se dibuja como silueta y no como el rig completo por el mismo motivo: tiene que
## leerse como un recuerdo y no como un cuerpo al que se le puede tirar. Usa las
## mismas cajas de `body_parts.gd`, así que la forma es la del personaje aunque el
## detalle no esté.
##
## Es un nodo por evento que se libera solo, igual que el fogonazo y el casquillo:
## no hay nada que administrar ni lista que limpiar.

const Parts := preload("res://scripts/body_parts.gd")

## Cuánto tarda en apagarse.
##
## [b]Corto a propósito.[/b] Es el margen para girar la cabeza, no una pista que
## dure lo suficiente como para apuntarle. Más largo que esto y esconderse deja de
## servir; más corto y el que se asoma en una esquina titila.
const SECONDS: float = 0.35

## Con cuánta opacidad arranca.
##
## No arranca en 1: el corte del rig a la silueta sería un salto de detalle, y
## entrando ya atenuado se lee como que algo se apagó, no como que algo cambió de
## dibujo.
const START_ALPHA: float = 0.55

var color: Color = Color.WHITE
var facing: float = 1.0

var _age: float = 0.0


func _process(delta: float) -> void:
	_age += delta
	if _age >= SECONDS:
		queue_free()
		return

	queue_redraw()


func _draw() -> void:
	var alpha := START_ALPHA * (1.0 - _age / SECONDS)
	var tint := Color(color.r, color.g, color.b, alpha)

	for part in Parts.PARTS:
		var size: Vector2 = part["size"]
		var offset: Vector2 = part["offset"]
		draw_rect(Rect2(offset - size * 0.5, size), tint)
