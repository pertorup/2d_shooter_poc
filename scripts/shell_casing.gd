extends RefCounted
class_name ShellCasing
## Casquillo que salta del arma, cae al piso y se apaga.
##
## [b]Es una receta, no una clase de nodo.[/b] La física —caída, rebote por rayo
## contra el escenario, apagado— es de [FallingDebris], que es donde vive porque el
## cargador que tira una recarga cae exactamente igual. Lo que queda acá es lo que
## distingue a un casquillo: de dónde sale, con cuánta fuerza y de qué color.
##
## Y queda como datos y no como una subclase porque **es** solo datos: no hay un
## solo comportamiento que un casquillo haga distinto. Una subclase que no cambia
## ningún método es una indirección que hay que leer para descubrir que no hacía
## nada.
##
## La base se toma por ruta y no por nombre de clase: el nombre global lo registra
## el editor en su caché, y esto tiene que poder cargarse también en una corrida
## headless recién clonada.
const Debris := preload("res://scripts/falling_debris.gd")

## Empuje del salto, en px/s. El rango es lo que hace que dos casquillos seguidos
## no caigan en el mismo lugar.
const SPEED_MIN: float = 105.0
const SPEED_MAX: float = 190.0

## Cuánto se abre el abanico de salida respecto de la diagonal hacia atrás y
## arriba, en grados a cada lado.
const SPREAD_DEGREES: float = 22.0

## Cuánto vive y a partir de cuándo se empieza a apagar, en segundos.
##
## Corto a propósito: no son decorado del mapa, son la prueba de que acabás de
## disparar. Dejarlos varios segundos con una SMG en la mano llena el piso de
## rectángulos que ya no informan nada y encima hay que dibujarlos.
const LIFETIME: float = 1.6
const FADE_FROM: float = 1.1

## Un casquillo de latón sobre cemento rebota poco y se muere ahí mismo.
const BOUNCE: float = 0.32

const SIZE: Vector2 = Vector2(6.0, 2.0)
const COLOR: Color = Color(0.85, 0.68, 0.32)
const SHELL_SIZE: Vector2 = Vector2(8.0, 4.0)
const SHELL_COLOR: Color = Color(0.78, 0.2, 0.15)


## Tira un casquillo desde [param at], saliendo hacia atrás y arriba respecto de
## [param aim]. Devuelve null si ya hay demasiadas piezas en pantalla.
##
## [param scale_hint] sale del tamaño del sprite del arma, igual que el fogonazo: el
## casquillo de la escopeta salta un poco más lejos que el de la pistola sin
## configurar uno por arma.
static func spawn(parent: Node, at: Vector2, aim: Vector2, scale_hint: float, weapon_id: String = "") -> Node2D:
	if parent == null or not Debris.has_room():
		return null

	var casing := Debris.new()
	casing.part_size = SIZE
	casing.color = COLOR
	casing.hot = 0.16
	if weapon_id == "escopeta":
		# El cartucho es de plástico rojo con culote de latón, y más gordo.
		casing.part_size = SHELL_SIZE
		casing.color = SHELL_COLOR
		casing.base = COLOR
		casing.hot = 0.0
	elif weapon_id == "rifle":
		casing.part_size = Vector2(8.0, 2.0)
	casing.lifetime = LIFETIME
	casing.fade_from = FADE_FROM
	casing.bounce = BOUNCE
	casing.z_index = 90

	# La expulsión es hacia atrás y arriba: es de donde sale un casquillo en un arma
	# real y, más importante, es la dirección en la que **no** tapa lo que el jugador
	# está mirando.
	var direction := (-aim * 0.45 + Vector2.UP).normalized().rotated(
		deg_to_rad(randf_range(-SPREAD_DEGREES, SPREAD_DEGREES))
	)
	var push := randf_range(SPEED_MIN, SPEED_MAX) * clampf(scale_hint / 22.0, 0.75, 1.35)
	casing.launch(direction, push, randf_range(-14.0, 14.0))

	parent.add_child(casing)
	casing.global_position = at
	return casing
