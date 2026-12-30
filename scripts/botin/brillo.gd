extends Node2D
## Un resplandor redondo que se suma al fondo.
##
## No es una luz: una PointLight2D más por cada arma tirada compite con las lámparas del
## mapa, y desde que la oscuridad esconde, además delataría a quien le pase cerca.

static var _soft: GradientTexture2D = null

var _color: Color = Color.WHITE
var _radius: float = 40.0


func _ready() -> void:
	show_behind_parent = true
	var add := CanvasItemMaterial.new()
	add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	add.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	material = add


func shine(color: Color, radius: float, strength: float) -> void:
	_color = Color(color, clampf(strength, 0.0, 1.0))
	_radius = radius
	visible = strength > 0.01
	queue_redraw()


func _draw() -> void:
	if _soft == null:
		var ramp := Gradient.new()
		ramp.set_color(0, Color(1, 1, 1, 1))
		ramp.set_color(1, Color(1, 1, 1, 0))
		ramp.add_point(0.35, Color(1, 1, 1, 0.38))
		_soft = GradientTexture2D.new()
		_soft.gradient = ramp
		_soft.fill = GradientTexture2D.FILL_RADIAL
		_soft.fill_from = Vector2(0.5, 0.5)
		_soft.fill_to = Vector2(1.0, 0.5)

	draw_texture_rect(_soft, Rect2(-Vector2.ONE * _radius, Vector2.ONE * _radius * 2.0), false, _color)
