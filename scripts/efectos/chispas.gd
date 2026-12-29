extends Node2D
## Un puñado de partículas de píxel que salen despedidas y se apagan: chispas de un
## tiro contra la chapa, astillas, brasas de una explosión, los restos de una muerte.
##
## [b]Dibuja cuadrados de 2 px alineados a la grilla del mundo[/b], que es lo que un
## emisor de Godot no hace: sus partículas caen entre píxeles y se ven de otro juego.
## Es adorno local, como los casquillos: usa `randf` porque no lo consulta nadie.

const MAX_ALIVE: int = 48
const CELL: float = 2.0

static var _alive: int = 0

## De recién nacida a apagada. Se recorre a escalones, sin mezclar.
var ramp: PackedColorArray = PackedColorArray([Color(1, 0.97, 0.8), Color(1, 0.7, 0.25), Color(0.75, 0.25, 0.08)])
var gravity: float = 620.0
var life: float = 0.35

## Cuánto del recorrido reciente se dibuja como estela, en segundos. 0 es un punto.
var streak: float = 0.02

var _at: PackedVector2Array = []
var _speed: PackedVector2Array = []
var _lasts: PackedFloat32Array = []
var _big: PackedByteArray = []
var _age: float = 0.0

static var _look: CanvasItemMaterial = null


static func has_room() -> bool:
	return _alive < MAX_ALIVE and Presentation.enabled()


## [param spread] es la apertura total alrededor de [param direction], en radianes.
func burst(count: int, direction: Vector2, spread: float, slow: float, fast: float, big: float = 0.2) -> void:
	for i in count:
		_at.append(Vector2.ZERO)
		_speed.append(direction.rotated(randf_range(-0.5, 0.5) * spread) * randf_range(slow, fast))
		_lasts.append(life * randf_range(0.45, 1.0))
		_big.append(1 if randf() < big else 0)


func _enter_tree() -> void:
	_alive += 1


func _exit_tree() -> void:
	_alive -= 1


func _ready() -> void:
	if _look == null:
		_look = CanvasItemMaterial.new()
		_look.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	material = _look


func _process(delta: float) -> void:
	_age += delta
	if _age >= life:
		queue_free()
		return

	for i in _at.size():
		_speed[i] = _speed[i] * exp(-1.6 * delta) + Vector2(0, gravity * delta)
		_at[i] += _speed[i] * delta

	queue_redraw()


func _draw() -> void:
	var shift := global_position.posmod(CELL)
	for i in _at.size():
		var t := _age / _lasts[i]
		if t >= 1.0:
			continue

		var color := ramp[mini(int(t * ramp.size()), ramp.size() - 1)]
		var side := CELL * (2.0 if _big[i] == 1 and t < 0.6 else 1.0)
		var steps := 1 + int(minf(_speed[i].length() * streak / CELL, 6.0))
		var back := _speed[i].normalized() * CELL
		for k in steps:
			var cell := ((_at[i] - back * k) / CELL).floor() * CELL - shift
			draw_rect(Rect2(cell, Vector2(side, side)), Color(color, color.a * (1.0 - float(k) / steps)))


## Lo que salta de una pared según de qué esté hecha.
static func impact(parent: Node, at: Vector2, normal: Vector2, surface: StringName) -> void:
	if parent == null or not has_room():
		return

	var sparks: Node2D = new()
	var count := 7
	var fast := 260.0
	match surface:
		&"metal":
			count = 10
			fast = 340.0
		&"madera":
			sparks.ramp = PackedColorArray([Color(1, 0.8, 0.45), Color(0.66, 0.42, 0.24), Color(0.38, 0.24, 0.15)])
			sparks.streak = 0.0
		&"goma":
			count = 5
			sparks.ramp = PackedColorArray([Color(1, 0.75, 0.4), Color(0.3, 0.32, 0.35), Color(0.18, 0.19, 0.22)])
			sparks.streak = 0.0
		_:
			sparks.ramp = PackedColorArray([Color(1, 0.9, 0.65), Color(0.68, 0.7, 0.68), Color(0.42, 0.45, 0.46)])
			sparks.streak = 0.006

	parent.add_child(sparks)
	sparks.global_position = at
	sparks.z_index = 90
	sparks.burst(count, normal, 2.3, 60.0, fast)
