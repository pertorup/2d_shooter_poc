class_name PlayerSkinPart
extends Resource
## Cómo se dibuja una parte del cuerpo bajo una skin dada.
##
## Es la traducción de un [BodyPart] a arte: qué textura, qué recorte, y los dos
## retoques que a veces hace falta permitirle a una skin sobre la geometría base.
##
## Lo que **no** puede tocar una skin es la silueta: el tamaño y el ancla salen
## de body_parts.gd salvo que se pisen acá a propósito, porque de esa misma
## geometría salen los hitboxes. Una skin que agrandara la cabeza haría una
## cabeza que se ve más grande de lo que se puede acertar.

@export var texture: Texture2D

## Recorte dentro de un spritesheet. Con region_enabled en false se usa la
## textura entera.
@export var region_enabled: bool = false
@export var region_rect: Rect2 = Rect2()

## Si el arte se estira hasta el tamaño de la parte. En false se dibuja a tamaño
## nativo: es lo que quiere una skin de pixel art, que no tolera escalas no
## enteras.
@export var fit_to_part_size: bool = true

## Cero deja el tamaño que define body_parts.gd. Distinto de cero lo pisa, y hay
## que saber que eso separa el dibujo del hitbox.
@export var part_size_override := Vector2.ZERO

## Negativo deja el ancla que define el rig.
@export var anchor_override := Vector2(-1.0, -1.0)

## Si le llega el color del equipo. Un arte con colores propios va en false.
@export var tintable: bool = true
