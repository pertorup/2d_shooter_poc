extends Node2D
## Fuego que se ve. No quema a nadie: el que quema es fuego_world.gd.
##
## Sirve para el piso, una pared, una persona y un cuerpo: cambia el tamaño. Su origen es el
## medio de la base, o el medio del borde pegado a la pared.

const SHADER := preload("res://scripts/fuego/fuego.gdshader")

var _sheet: ColorRect = null
var _look: ShaderMaterial = null
var _strength: float = 0.0


## [param solid] es cuánto tapa lo que tiene atrás. [param wall] es para qué lado mira la
## pared, o 0 si arde desde el piso.
func setup(size: Vector2, wall: float = 0.0, solid: float = 1.0) -> void:
	if _sheet == null:
		_look = ShaderMaterial.new()
		_look.shader = SHADER
		_look.set_shader_parameter("semilla", randf())
		_look.set_shader_parameter("fuerza", _strength)
		_sheet = ColorRect.new()
		_sheet.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_sheet.material = _look
		add_child(_sheet)
	_sheet.size = size
	_look.set_shader_parameter("tam", size)
	_look.set_shader_parameter("pared", wall)
	_look.set_shader_parameter("opaco", solid)
	if wall == 0.0:
		_sheet.position = Vector2(-size.x * 0.5, -size.y)
	else:
		_sheet.position = Vector2(0.0 if wall > 0.0 else -size.x, -size.y * 0.5)


## Cuánto le falta el piso, de 0 a 1. Apoyado, la base es recta; en el aire eso se ve como
## un corte, así que se redondea.
func loosen(amount: float) -> void:
	_look.set_shader_parameter("suelto", amount)


func burn(strength: float) -> void:
	_strength = strength
	visible = strength > 0.01
	_look.set_shader_parameter("fuerza", strength)
