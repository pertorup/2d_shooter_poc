extends Node2D
## El arco que deja un golpe de arma de mano. Llega exactamente hasta donde pega.

const SECONDS: float = 0.16
const STEPS: int = 16

var _reach: float = 60.0
var _arc: float = 1.6
var _side: float = 1.0
var _age: float = 0.0


func setup(aim: Vector2, reach: float, arc_degrees: float) -> void:
	rotation = aim.angle()
	_reach = reach
	_arc = deg_to_rad(arc_degrees)
	_side = 1.0 if aim.x >= 0.0 else -1.0
	var plain := CanvasItemMaterial.new()
	plain.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	plain.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = plain


func _process(delta: float) -> void:
	_age += delta
	if _age >= SECONDS:
		queue_free()
		return
	queue_redraw()


func _draw() -> void:
	# De arriba hacia abajo, y la punta de adelante es la que más brilla.
	var done := clampf(_age / (SECONDS * 0.55), 0.05, 1.0)
	var alpha := 0.6 * (1.0 - _age / SECONDS)
	for i in STEPS:
		var from := float(i) / STEPS * done
		var to := float(i + 1) / STEPS * done
		var a := Vector2.from_angle((from - 0.5) * _arc * _side)
		var b := Vector2.from_angle((to - 0.5) * _arc * _side)
		var thick := _reach * 0.30 * sin(PI * clampf(to, 0.04, 0.96))
		draw_colored_polygon(PackedVector2Array([
			a * _reach, b * _reach, b * (_reach - thick - 1.0), a * (_reach - thick - 1.0),
		]), Color(0.85, 0.93, 1.0, alpha * to / done))
