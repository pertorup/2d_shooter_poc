extends Node2D
class_name ShellCasing
## Casquillo que salta del arma, cae al piso y se apaga.
##
## [b]Es adorno puro y local.[/b] No viaja por red, no entra en la simulación, no
## colisiona con nadie y nadie lo consulta: cada máquina tira los suyos cuando ve
## un disparo —el propio y el de los rivales— y si dos pantallas no coinciden en
## dónde cayó uno, no pasa absolutamente nada. Por eso acá sí se usa `randf_range`,
## que es justo lo que el cono del arma no puede usar (ver weapon_recoil.gd): ahí el
## azar tiene que dar lo mismo en todas las máquinas, acá da lo mismo que no.
##
## Vive en el mundo y no colgado del personaje: un casquillo que ya cayó al piso
## tiene que quedarse donde cayó, y colgado del rig se iría caminando con el que
## disparó.

## Empuje del salto, en px/s. El rango es lo que hace que dos casquillos seguidos
## no caigan en el mismo lugar.
const SPEED_MIN: float = 105.0
const SPEED_MAX: float = 190.0

## Cuánto se abre el abanico de salida respecto de la diagonal hacia atrás y
## arriba, en grados a cada lado.
const SPREAD_DEGREES: float = 22.0

## Gravedad propia, sin pasar por Tuning: esto no es simulación y no tiene por qué
## seguir al personaje si alguien ajusta la gravedad del juego desde el panel.
const GRAVITY: float = 1100.0

## Cuánta velocidad conserva en cada rebote y cuánta pierde de costado. Un
## casquillo de latón sobre cemento rebota poco y se muere ahí mismo.
const BOUNCE: float = 0.32
const FRICTION: float = 0.7

## Rebotes después de los cuales se queda quieto, y velocidad por debajo de la
## cual ya no vale la pena seguir moviéndolo.
const MAX_BOUNCES: int = 3
const REST_SPEED: float = 26.0

## Cuánto vive y a partir de cuándo se empieza a apagar, en segundos.
##
## Corto a propósito: no son decorado del mapa, son la prueba de que acabás de
## disparar. Dejarlos varios segundos con una SMG en la mano llena el piso de
## rectángulos que ya no informan nada y encima hay que dibujarlos.
const LIFETIME: float = 1.6
const FADE_FROM: float = 1.1

## Techo de casquillos vivos en la pantalla, entre todos los jugadores.
##
## Es una red de contención, no la vida útil: con la partida llena y todos con la
## SMG apretada son 90 casquillos por segundo, y el que le sobra al ojo le cuesta
## un raycast por cuadro a la CPU. Al llegar al techo, un disparo simplemente no
## tira casquillo — que es invisible en medio de ese caos.
const MAX_ALIVE: int = 64

static var _alive: int = 0

## Capa del escenario, la misma contra la que se resuelven las balas.
const WORLD_LAYER: int = 1

const SIZE: Vector2 = Vector2(5.0, 2.0)
const COLOR: Color = Color(0.85, 0.68, 0.32)

var _velocity: Vector2 = Vector2.ZERO
var _spin: float = 0.0
var _age: float = 0.0
var _bounces: int = 0

## Si ya se quedó quieto. A partir de ahí no se consulta más la física: solo queda
## esperar a que se apague.
var _resting: bool = false


## Tira un casquillo desde [param at], saliendo hacia atrás y arriba respecto de
## [param aim]. Devuelve null si ya hay demasiados en pantalla.
##
## [param scale_hint] sale del tamaño del sprite del arma, igual que el fogonazo: el
## casquillo de la escopeta salta un poco más lejos que el de la pistola sin
## configurar uno por arma.
static func spawn(parent: Node, at: Vector2, aim: Vector2, scale_hint: float) -> Node2D:
	if parent == null or _alive >= MAX_ALIVE:
		return null

	var casing := ShellCasing.new()
	# La expulsión es hacia atrás y arriba: es de donde sale un casquillo en un arma
	# real y, más importante, es la dirección en la que **no** tapa lo que el jugador
	# está mirando.
	var direction := (-aim * 0.45 + Vector2.UP).normalized().rotated(
		deg_to_rad(randf_range(-SPREAD_DEGREES, SPREAD_DEGREES))
	)
	var push := randf_range(SPEED_MIN, SPEED_MAX) * clampf(scale_hint / 22.0, 0.75, 1.35)

	casing._velocity = direction * push
	casing._spin = randf_range(-14.0, 14.0)
	casing.rotation = randf_range(0.0, TAU)
	casing.z_index = 90

	parent.add_child(casing)
	casing.global_position = at
	return casing


func _ready() -> void:
	_alive += 1


func _exit_tree() -> void:
	_alive -= 1


func _process(delta: float) -> void:
	_age += delta
	if _age >= LIFETIME:
		queue_free()
		return

	if not _resting:
		_advance(delta)

	queue_redraw()


## Un paso de vuelo, con el rebote resuelto contra el escenario.
##
## El escenario se consulta con un rayo igual que las balas, y por el mismo motivo:
## es lo único con lo que un casquillo se tiene que chocar. No se usa un
## RigidBody2D —que sería lo obvio— porque eso mete un cuerpo de física de verdad
## por cada disparo, con su lugar en el árbol de colisiones y su costo por cuadro,
## para algo que solo tiene que caer y quedarse quieto.
func _advance(delta: float) -> void:
	_velocity.y += GRAVITY * delta
	rotation += _spin * delta

	var from := global_position
	var to := from + _velocity * delta

	var query := PhysicsRayQueryParameters2D.create(from, to)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	# Solo el escenario: los personajes están en otra capa y un casquillo no puede
	# quedarse trabado contra alguien que pasaba.
	query.collision_mask = WORLD_LAYER

	var hit := get_world_2d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		global_position = to
		return

	var normal: Vector2 = hit["normal"]
	# Un pelo separado de la superficie: apoyado exacto, el rayo del cuadro
	# siguiente arranca adentro y el casquillo se hunde.
	global_position = (hit["position"] as Vector2) + normal * 0.5

	_bounces += 1
	_velocity = _velocity.bounce(normal) * BOUNCE
	# La componente que va a lo largo del piso también se frena: sin esto, el
	# casquillo se desliza por la plataforma como si estuviera en hielo.
	_velocity -= _velocity.slide(normal) * (1.0 - FRICTION)
	_spin *= 0.45

	if _bounces >= MAX_BOUNCES or _velocity.length() < REST_SPEED:
		_resting = true
		_velocity = Vector2.ZERO


func _draw() -> void:
	var alpha := 1.0
	if _age > FADE_FROM:
		alpha = clampf(1.0 - (_age - FADE_FROM) / (LIFETIME - FADE_FROM), 0.0, 1.0)

	# Un rectángulo apoyado en su centro: el nodo ya está girado, así que gira con él
	# y se ve dar vueltas en el aire.
	draw_rect(Rect2(-SIZE * 0.5, SIZE), Color(COLOR, alpha))
