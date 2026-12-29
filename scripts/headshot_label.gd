extends Label
## "HEADSHOT", que salta de la cabeza de la víctima y se apaga.
##
## La dispara el servidor, que es el único que sabe si el tiro entró por la
## cabeza, y solo hacia quien lo consiguió: mostrarla a todos con diez bots
## disparando sería un cartel permanente.
##
## [b]Está en el mundo aunque el nodo viva en la interfaz.[/b] Cada cuadro se ubica
## sobre el punto donde pegó el tiro y a la escala de la cámara, así que cada píxel de
## la letra mide lo mismo que uno del escenario. Suelto en el medio de la pantalla se
## leía como un aviso de otro programa.

const Chispas := preload("res://scripts/efectos/chispas.gd")

const POP_IN: float = 0.1
const HOLD: float = 0.5
const FADE_OUT: float = 0.35

const POP_SCALE: float = 1.7

## Arriba de la barra de vida, y cuánto más sube mientras se apaga.
const LIFT: float = 62.0
const RISE: float = 16.0

## Cuánto se acerca como mucho al borde: a un rival fuera de cuadro también se le
## puede pegar, y el premio tiene que verse igual.
const MARGIN: float = 24.0

const HOT: Color = Color(1.0, 1.0, 0.92)
const WARM: Color = Color(1.0, 0.79, 0.25)

var _tween: Tween
var _at: Vector2 = Vector2.ZERO
var _rise: float = 0.0
var _pop: float = 1.0
var _flash: float = 0.0


func _ready() -> void:
	modulate.a = 0.0


func show_headshot(at: Vector2) -> void:
	# Un headshot puede pisar al anterior; sin cortar el tween previo los dos se
	# pelean por la opacidad y queda titilando.
	if _tween != null and _tween.is_running():
		_tween.kill()

	_at = at
	_rise = 0.0
	_pop = POP_SCALE
	_flash = 1.0
	modulate.a = 1.0
	_place()
	_sparks()

	_tween = create_tween()
	_tween.tween_property(self, "_pop", 1.0, POP_IN).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_tween.tween_property(self, "_flash", 0.0, 0.12)
	_tween.tween_interval(HOLD)
	_tween.tween_property(self, "modulate:a", 0.0, FADE_OUT)
	_tween.parallel().tween_property(self, "_rise", RISE, FADE_OUT)


func _process(_delta: float) -> void:
	if modulate.a > 0.0:
		_place()


func _place() -> void:
	var view := get_viewport().get_canvas_transform()
	var zoom := view.get_scale().x
	size = get_minimum_size()
	pivot_offset = size * 0.5
	scale = Vector2.ONE * zoom * _pop
	self_modulate = WARM.lerp(HOT, _flash)

	var center := view * (_at - Vector2(0.0, LIFT + snappedf(_rise, 2.0)))
	var reach := size * 0.5 * zoom + Vector2.ONE * MARGIN
	var screen := get_viewport_rect().size
	if screen.x > reach.x * 2.0 and screen.y > reach.y * 2.0:
		center = center.clamp(reach, screen - reach)
	position = (center - pivot_offset).round()


## Los pedazos del casco, que atan el cartel a lo que pasó.
func _sparks() -> void:
	var world := get_tree().current_scene.get_node_or_null("Projectiles") if get_tree().current_scene != null else null
	if world == null or not Chispas.has_room():
		return

	var bits := Chispas.new()
	bits.life = 0.5
	world.add_child(bits)
	bits.global_position = _at - Vector2(0, 18)
	bits.z_index = 95
	bits.burst(14, Vector2.UP, 3.6, 90.0, 320.0, 0.4)


## Dos remaches y una raya de peligro, como una chapa de la planta.
func _draw() -> void:
	var y := size.y + 1.0
	var x := 2.0
	while x < size.x - 6.0:
		draw_rect(Rect2(x, y, 4.0, 2.0), Color.WHITE)
		x += 8.0
