extends Node2D
class_name FallingDebris
## Algo que salta del arma, cae al piso y se apaga: un casquillo, un cargador
## vacío.
##
## [b]Es adorno puro y local.[/b] No viaja por red, no entra en la simulación, no
## colisiona con nadie y nadie lo consulta: cada máquina tira los suyos cuando ve
## un disparo o una recarga —los propios y los de los rivales— y si dos pantallas
## no coinciden en dónde cayó uno, no pasa absolutamente nada. Por eso acá sí se
## usa `randf_range`, que es justo lo que el cono del arma no puede usar (ver
## weapon_recoil.gd): ahí el azar tiene que dar lo mismo en todas las máquinas, acá
## da lo mismo que no.
##
## Vive en el mundo y no colgado del personaje: algo que ya cayó al piso tiene que
## quedarse donde cayó, y colgado del rig se iría caminando con el que disparó.
##
## [b]Por qué esta clase existe.[/b] La física —caída, rebote contra el escenario
## por rayo, apagado— era del casquillo y ya estaba resuelta con cuidado. El
## cargador que tira una recarga cae exactamente igual, solo más grande y más
## pesado, así que lo que cambia son números y el dibujo, no el comportamiento.
## Las subclases declaran esos números en [method _ready] y el resto es de acá.

## Capa del escenario, la misma contra la que se resuelven las balas.
const WORLD_LAYER: int = 1

## Techo de piezas vivas en la pantalla, entre todas y entre todos los jugadores.
##
## Es una red de contención, no la vida útil: con la partida llena y todos con la
## SMG apretada son 90 casquillos por segundo, y el que le sobra al ojo le cuesta
## un rayo por cuadro a la CPU. Al llegar al techo, un disparo simplemente no tira
## casquillo — que es invisible en medio de ese caos.
##
## [b]El presupuesto es uno solo para casquillos y cargadores[/b], y eso es
## deliberado: lo que hay que acotar es cuántos rayos por cuadro se pagan, no de
## qué tipo son. Un cargador que no sale porque había 72 casquillos en el piso es
## un caso raro —una recarga cada varios segundos contra quince disparos— y pasa
## justo cuando la pantalla ya está saturada.
const MAX_ALIVE: int = 72

static var _alive: int = 0

## Tamaño y color del rectángulo. Los pone la subclase.
var part_size: Vector2 = Vector2(5.0, 2.0)
var color: Color = Color(0.85, 0.68, 0.32)

## Color de la primera celda —el culote de un cartucho—, o transparente para que
## salga del propio [member color].
var base: Color = Color(0, 0, 0, 0)

## Segundos que tarda en enfriarse si sale al rojo. 0 es una pieza fría.
var hot: float = 0.0

const CELL: float = 2.0

## Cuánto vive y a partir de cuándo se empieza a apagar, en segundos.
var lifetime: float = 1.6
var fade_from: float = 1.1

## Cuánta velocidad conserva en cada rebote y cuánta pierde de costado.
var bounce: float = 0.32
var friction: float = 0.7

## Rebotes después de los cuales se queda quieto, y velocidad por debajo de la
## cual ya no vale la pena seguir moviéndolo.
var max_bounces: int = 3
var rest_speed: float = 26.0

## Gravedad propia, sin pasar por Tuning: esto no es simulación y no tiene por qué
## seguir al personaje si alguien ajusta la gravedad del juego desde el panel.
var gravity: float = 1100.0

var _velocity: Vector2 = Vector2.ZERO
var _spin: float = 0.0
var _age: float = 0.0
var _bounces: int = 0

## Si ya se quedó quieto. A partir de ahí no se consulta más la física: solo queda
## esperar a que se apague.
var _resting: bool = false


## Si queda lugar en pantalla para una pieza más. Se pregunta **antes** de
## instanciar: crear el nodo y descubrir después que no cabía es pagar la
## asignación igual.
static func has_room() -> bool:
	return _alive < MAX_ALIVE


## Lanza la pieza. [param direction] no hace falta que venga normalizada.
func launch(direction: Vector2, speed: float, spin: float) -> void:
	_velocity = direction.normalized() * speed
	_spin = spin
	rotation = randf_range(0.0, TAU)


func _ready() -> void:
	_alive += 1


func _exit_tree() -> void:
	_alive -= 1


func _process(delta: float) -> void:
	_age += delta
	if _age >= lifetime:
		queue_free()
		return

	if not _resting:
		_advance(delta)

	queue_redraw()


## Un paso de vuelo, con el rebote resuelto contra el escenario.
##
## El escenario se consulta con un rayo igual que las balas, y por el mismo motivo:
## es lo único con lo que esto se tiene que chocar. No se usa un RigidBody2D —que
## sería lo obvio— porque eso mete un cuerpo de física de verdad por cada disparo,
## con su lugar en el árbol de colisiones y su costo por cuadro, para algo que solo
## tiene que caer y quedarse quieto.
func _advance(delta: float) -> void:
	_velocity.y += gravity * delta
	rotation += _spin * delta

	var from := global_position
	var to := from + _velocity * delta

	var query := PhysicsRayQueryParameters2D.create(from, to)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	# Solo el escenario: los personajes están en otra capa y esto no puede quedarse
	# trabado contra alguien que pasaba.
	query.collision_mask = WORLD_LAYER

	var hit := get_world_2d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		global_position = to
		return

	var normal: Vector2 = hit["normal"]
	# Un pelo separado de la superficie: apoyado exacto, el rayo del cuadro
	# siguiente arranca adentro y la pieza se hunde.
	global_position = (hit["position"] as Vector2) + normal * 0.5

	_bounces += 1
	_velocity = _velocity.bounce(normal) * bounce
	# La componente que va a lo largo del piso también se frena: sin esto, la pieza
	# se desliza por la plataforma como si estuviera en hielo.
	_velocity -= _velocity.slide(normal) * (1.0 - friction)
	_spin *= 0.45

	if _bounces >= max_bounces or _velocity.length() < rest_speed:
		_resting = true
		_velocity = Vector2.ZERO


## Cuánto se ve, ya con el apagado del final aplicado.
func _alpha() -> float:
	if _age <= fade_from:
		return 1.0

	return clampf(1.0 - (_age - fade_from) / maxf(0.0001, lifetime - fade_from), 0.0, 1.0)


## Se dibuja como una tira de píxeles de 2, con la punta clara y el culote oscuro, y
## el giro va de a octavos: en esos ángulos los píxeles caen parejos en la grilla.
func _draw() -> void:
	var alpha := _alpha()
	var turn := snappedf(rotation, PI * 0.25)
	var along := Vector2.RIGHT.rotated(turn)
	var side := along.orthogonal()
	along /= maxf(absf(along.x), absf(along.y))
	side /= maxf(absf(side.x), absf(side.y))

	# Se deshace el giro del nodo: el dibujo ya lo trae, redondeado.
	draw_set_transform(Vector2.ZERO, -rotation)
	var cells := Vector2i((part_size / CELL).round().max(Vector2.ONE))
	var shift := global_position.posmod(CELL)
	var heat := clampf(1.0 - _age / hot, 0.0, 1.0) if hot > 0.0 else 0.0
	for y in cells.y:
		for x in cells.x:
			var tone := color
			if x == 0:
				tone = base if base.a > 0.0 else color.darkened(0.4)
			elif x == cells.x - 1:
				tone = color.lightened(0.35)
			if y > 0:
				tone = tone.darkened(0.25)
			tone = tone.lerp(Color(1.0, 0.55, 0.15), heat)
			var at := (along * (x - cells.x / 2) + side * (y - cells.y / 2)).round() * CELL
			draw_rect(Rect2(at - shift, Vector2(CELL, CELL)), Color(tone, alpha))
