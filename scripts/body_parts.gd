extends RefCounted
## Geometría del personaje, en coordenadas locales con el origen en el centro
## del cuerpo (el mismo que usa el CharacterBody2D).
##
## Este archivo es la única fuente de verdad: lo consume tanto el armado visual
## (player_rig.gd) como la detección de impactos (player.gd). Si el dibujo y el
## hitbox se definieran por separado, cualquier retoque de arte los haría
## divergir y quedaría una cabeza que se ve en un lugar y se golpea en otro.
##
## Cuando lleguen los sprites, estos tamaños pasan a ser el recorte del
## spritesheet y los offsets siguen valiendo igual.

## El cuerpo entero mide 32x48, así que va de y=-24 a y=+24.
const BODY_SIZE := Vector2(32, 48)

## Las partes se apilan sin huecos: cabeza -24..-12, torso -12..+10,
## piernas +10..+24.
const PARTS: Array[Dictionary] = [
	{"name": "Legs", "offset": Vector2(0, 17), "size": Vector2(20, 14), "shade": -0.25},
	{"name": "Torso", "offset": Vector2(0, -1), "size": Vector2(24, 22), "shade": 0.0},
	{"name": "Head", "offset": Vector2(0, -18), "size": Vector2(14, 12), "shade": 0.3},
]

## Zona de headshot. Es deliberadamente angosta —14 de ancho contra 32 del
## cuerpo— para que acertarla cueste: son unos 170 px² sobre 1536 del total,
## alrededor del 11% de la silueta.
const HEAD_OFFSET := Vector2(0, -18)
const HEAD_SIZE := Vector2(14, 12)

## Hombro desde el que sale el brazo que sostiene el arma.
const SHOULDER := Vector2(2, -4)
const ARM_OFFSET := Vector2(9, 0)
const ARM_SIZE := Vector2(16, 5)

## Dónde se engancha el arma, medido desde el hombro.
const GRIP := Vector2(17, 0)
