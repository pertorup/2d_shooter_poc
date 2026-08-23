extends RefCounted
class_name MagazineDrop
## Cargador vacío que cae al piso cuando empieza una recarga.
##
## Es una receta sobre [FallingDebris], igual que [ShellCasing] y por el mismo
## motivo: comparte la física con el casquillo y se diferencia en lo que importa,
## que son números. No salta, **cae**. Un casquillo lo escupe el arma con fuerza; un
## cargador la mano lo suelta, así que sale casi sin velocidad y se va derecho para
## abajo.
##
## [b]Es la señal más legible de que alguien está recargando.[/b] A distancia, el
## brazo bajando el arma es un movimiento chico y se puede confundir con cualquier
## otro; un objeto cayendo al piso no. Por eso vive más que un casquillo: lo que
## informa no es el instante en que sale, es que quedó ahí tirado dos segundos
## después de que el rival se comprometió a una recarga.

## La base se toma por ruta y no por nombre de clase: el nombre global lo registra
## el editor en su caché, y estos scripts tienen que poder cargarse también en una
## corrida headless recién clonada.
const Debris := preload("res://scripts/falling_debris.gd")

## Empuje al soltarlo, en px/s. Bajísimo a propósito: es un objeto que se suelta,
## y el rango solo existe para que dos recargas seguidas no lo dejen en el mismo
## píxel.
const SPEED_MIN: float = 18.0
const SPEED_MAX: float = 46.0

## Cuánto se abre respecto de la vertical, en grados a cada lado. Angosto: cae
## junto a los pies del que recarga, que es donde tiene que quedar para que se lea
## de quién es.
const SPREAD_DEGREES: float = 16.0

## Vive más que un casquillo y se apaga más lento: ver la cabecera.
const LIFETIME: float = 2.8
const FADE_FROM: float = 2.1

## Un cargador de polímero cargado de resorte no rebota casi nada, y frena en el
## piso mucho más que el latón.
const BOUNCE: float = 0.16
const FRICTION: float = 0.45
const MAX_BOUNCES: int = 2

## Cuánto del arma mide el cargador. Sale del sprite del arma por el mismo motivo
## que el casquillo usa `scale_hint`: el cargador de la SMG se ve más grande que el
## de la pistola sin tener que declarar uno por arma.
const WIDTH_RATIO: float = 0.22
const HEIGHT_RATIO: float = 1.6
const WIDTH_RANGE := Vector2(3.5, 7.0)
const HEIGHT_RANGE := Vector2(6.0, 11.0)

## Cuánto más oscuro que el arma. El cargador es la pieza sucia del conjunto, y
## además así se distingue del arma en el aire.
const DARKEN: float = 0.45


## Suelta el cargador del arma [param def] desde [param at]. [param facing] es +1
## si el personaje mira a la derecha, para que el cargador se vaya un pelo hacia
## atrás en vez de caer sobre el arma.
##
## Devuelve null si ya hay demasiadas piezas en pantalla, igual que el casquillo.
static func spawn(parent: Node, at: Vector2, def: Dictionary, facing: float) -> Node2D:
	if parent == null or not Debris.has_room():
		return null

	var sprite: Vector2 = def.get("sprite_size", Vector2(16, 5))

	var mag := Debris.new()
	mag.part_size = Vector2(
		clampf(sprite.x * WIDTH_RATIO, WIDTH_RANGE.x, WIDTH_RANGE.y),
		clampf(sprite.y * HEIGHT_RATIO, HEIGHT_RANGE.x, HEIGHT_RANGE.y)
	)
	mag.color = (def.get("sprite_color", Color.WHITE) as Color).darkened(DARKEN)
	mag.lifetime = LIFETIME
	mag.fade_from = FADE_FROM
	mag.bounce = BOUNCE
	mag.friction = FRICTION
	mag.max_bounces = MAX_BOUNCES
	# Por detrás del personaje: el cargador sale de abajo del arma y lo primero que
	# hace es pasar por delante de las piernas, lo cual queda raro.
	mag.z_index = 4

	var direction := (Vector2.DOWN + Vector2(-0.35 * facing, 0.0)).rotated(
		deg_to_rad(randf_range(-SPREAD_DEGREES, SPREAD_DEGREES))
	)
	mag.launch(direction, randf_range(SPEED_MIN, SPEED_MAX), randf_range(-4.0, 4.0))

	parent.add_child(mag)
	mag.global_position = at
	return mag
