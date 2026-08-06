class_name PlayerSkin
extends Resource
## Un aspecto completo del personaje: el arte de cada parte más lo que trae
## puesto.
##
## Es un [Resource], o sea un archivo .tres editable desde el inspector y
## versionable. Agregar una skin al juego es agregar un archivo: no se toca ni
## una línea de player.gd ni de player_rig.gd.
##
## [b]Se aplica por nombre de nodo, no por índice ni por ruta.[/b] Una skin que
## solo define "Head" cambia la cabeza y deja el resto como está, y una que
## nombra una parte que este rig no tiene se ignora sin romper nada. Eso es lo
## que permite que una skin vieja siga cargando después de agregarle partes al
## personaje —una mochila, un segundo brazo— sin tener que reeditar todas las
## skins existentes.
##
## [b]Por red viaja el id, no el recurso.[/b] Igual que el catálogo de armas:
## las máquinas comparten build, así que comparten skins, y mandar el nombre
## alcanza. Nunca mandar rutas de archivo ni texturas.

## Identificador estable. Es lo único de esta clase que puede viajar por red.
@export var id: StringName = &""

## Nombre visible.
@export var display_name: String = ""

## Nombre de nodo ([StringName]) -> [PlayerSkinPart].
##
## Las claves son los nombres de los BodyPart del rig: "Head", "Torso",
## "FrontArm", "BackArm", "FrontLeg", "BackLeg".
@export var parts: Dictionary = {}

## slot_id ([StringName]) -> [PackedScene]. Lo que la skin trae puesto de fábrica:
## un casco, una mochila, un jetpack.
@export var attachments: Dictionary = {}

## Si el color del equipo se sigue aplicando encima. Una skin con paleta propia
## va en false, y entonces el peer se distingue por el aura y la barra de vida y
## no por el cuerpo.
@export var accepts_team_tint: bool = true


func part_for(part_name: StringName) -> PlayerSkinPart:
	return parts.get(part_name, null) as PlayerSkinPart
