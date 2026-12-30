extends Node2D
## La máquina expendedora de inyecciones. Se apoya en el piso, igual que un cofre.
##
## Da una y queda vacía hasta que la barra de arriba se llena otra vez. No sabe a quién
## se la da: eso es de loot_world.gd.

const Kit := preload("res://scripts/arte/kit.gd")
const Brillo := preload("res://scripts/botin/brillo.gd")
const Gauge := preload("res://scripts/jetpack_gauge.gd")

const SIZE := Vector2(48, 76)

## Hasta dónde llega la mano, para cada lado, medido contra el centro del personaje.
const REACH := Vector2(42, 60)

## A qué altura van el círculo y el cartel: arriba de todo, sin tapar la barra.
const LIFT: float = 122.0

const READY := Color("#6cf08a")

## La barra, medida desde la base. Va alta para que no la tape quien está parado adelante.
const BAR := Rect2(-18, -70, 36, 8)
const BAR_STEP: float = 2.0

## Entre qué ticks se recarga. Los dos viajan, así todas las máquinas ven la misma barra.
var emptied: int = 0
var ready_at: int = 0

var _age: float = 0.0
var _glow: Brillo = null
var _bar: Node2D = null
var _was_ready: bool = true


func _ready() -> void:
	z_index = 1
	set_process(Presentation.enabled())
	if not Presentation.enabled():
		return

	material = Kit.pixel_material()
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_glow = Brillo.new()
	_glow.position = Vector2(0, -44)
	add_child(_glow)

	# Sin iluminar: es una pantalla encendida, se tiene que leer a oscuras.
	_bar = Node2D.new()
	var plain := CanvasItemMaterial.new()
	plain.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	_bar.material = plain
	_bar.draw.connect(_draw_bar)
	add_child(_bar)


func reach_rect() -> Rect2:
	return Rect2(global_position - REACH, Vector2(REACH.x * 2.0, REACH.y + 8.0))


func charged(tick: int) -> bool:
	return tick >= ready_at


## Cuánto lleva recargado, de 0 a 1.
func charge(tick: int) -> float:
	if charged(tick):
		return 1.0

	return clampf(float(tick - emptied) / maxf(1.0, ready_at - emptied), 0.0, 1.0)


func empty(from: int, until: int) -> void:
	emptied = from
	ready_at = until


func refill() -> void:
	empty(0, 0)


func _process(delta: float) -> void:
	_age += delta
	var full := charged(NetworkTime.tick)
	if full != _was_ready:
		_was_ready = full
		queue_redraw()

	_glow.shine(READY, 58.0, 0.34 + 0.10 * sin(_age * 2.6) if full else 0.0)
	_bar.queue_redraw()


func _draw() -> void:
	var art := Kit.lit("maquina" if _was_ready else "maquina_vacia")
	if art != null:
		var size := art.get_size() * float(Kit.PIXEL)
		draw_texture_rect(art, Rect2(Vector2(-size.x * 0.5, -size.y), size), false)


## El color es del lugar y no del nivel: el rojo queda siempre a la izquierda y el verde
## aparece recién al final.
func _draw_bar() -> void:
	var level := charge(NetworkTime.tick)
	_bar.draw_rect(BAR, Color("#0b0f12"))
	var steps := int(BAR.size.x / BAR_STEP)
	var lit := floori(level * steps)
	for i in lit:
		var color: Color = Gauge.fuel_color(float(i) / (steps - 1))
		if level >= 1.0:
			color = color.lightened(0.14 + 0.14 * sin(_age * 5.0))
		_bar.draw_rect(
			Rect2(BAR.position + Vector2(i * BAR_STEP, 0), Vector2(BAR_STEP, BAR.size.y)), color
		)
