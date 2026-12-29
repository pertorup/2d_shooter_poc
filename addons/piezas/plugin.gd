@tool
extends EditorPlugin
## Manijas para estirar las piezas del escenario arrastrando, en el editor 2D.
##
## [b]Existe porque Godot no las da solas.[/b] Un `Node2D` con un `size` exportado
## se edita tipeando dos números en el Inspector: para diseñar un nivel eso es
## inutilizable, y es lo que hacía que la pieza pareciera un rectángulo fijo. Los
## métodos `_edit_use_rect` y compañía **no se pueden sobrescribir desde GDScript**
## —son nativos de `CanvasItem`, el motor llama a los suyos y avisa que el tuyo no
## va a correr nunca—, así que el camino que queda es este: un plugin de editor que
## dibuja las manijas sobre el viewport y se queda con el arrastre.
##
## La alternativa era hacer que el `CollisionShape2D` fuera un hijo de verdad y
## dejar que el diseñador arrastre sus manijas nativas. Se descartó porque
## devolvería al archivo del nivel la forma de colisión de cada bloque —una
## `sub_resource` por pieza— que es exactamente lo que se sacó al crear la pieza
## para que un mapa se pueda leer en un diff.

const BLOCK := preload("res://scripts/pieces/block.gd")

## Radio en píxeles de pantalla para agarrar una manija.
const GRAB: float = 7.0

## A cuánto se redondea el arrastre. Con Ctrl apretado no redondea.
##
## Ocho y no uno: un mapa en el que cada borde cae donde cayó el mouse se ve
## desprolijo aunque cada pieza esté bien, y alinear a ojo dos paredes que tienen
## que ser la misma es trabajo que la grilla hace gratis.
const SNAP: float = 8.0

## Las ocho manijas, como fracción del rectángulo desde su esquina superior
## izquierda. El orden no importa; lo que importa es que el ancla de cada una es
## la opuesta, y eso sale de restarle 1.
const HANDLES: Array[Vector2] = [
	Vector2(0, 0), Vector2(0.5, 0), Vector2(1, 0),
	Vector2(0, 0.5), Vector2(1, 0.5),
	Vector2(0, 1), Vector2(0.5, 1), Vector2(1, 1),
]

var _target: Node2D = null
var _dragging: int = -1

## Medida y posición al empezar a arrastrar, para poder deshacer de una.
var _from_size: Vector2 = Vector2.ZERO
var _from_position: Vector2 = Vector2.ZERO


func _handles(object: Object) -> bool:
	return object is Node2D and object.get_script() == BLOCK


func _edit(object: Object) -> void:
	_target = object as Node2D
	_dragging = -1
	update_overlays()


func _make_visible(visible: bool) -> void:
	if not visible:
		_target = null
		_dragging = -1
		update_overlays()


## La medida de la pieza, tipada.
##
## `_target` es un `Node2D` y `size` se la pone su script, así que leerla directo
## devuelve Variant y el proyecto trata esa inferencia como error. Un solo lugar
## que lo declara es mejor que un cast en cada uso.
func _size() -> Vector2:
	return _target.size


## De coordenadas locales de la pieza a píxeles del viewport del editor.
func _to_screen() -> Transform2D:
	return _target.get_viewport_transform() * _target.get_global_transform()


## Dónde cae cada manija en pantalla.
func _handle_positions() -> Array[Vector2]:
	var rect := Rect2(-_size() * 0.5, _size())
	var xform := _to_screen()

	var points: Array[Vector2] = []
	for anchor in HANDLES:
		points.append(xform * (rect.position + rect.size * anchor))

	return points


func _forward_canvas_draw_over_viewport(overlay: Control) -> void:
	if not is_instance_valid(_target):
		return

	# El contorno además de las manijas: sin él, una pieza sin textura y del color
	# del fondo no se sabe dónde termina, que es justo cuando uno la quiere estirar.
	var rect := Rect2(-_size() * 0.5, _size())
	var xform := _to_screen()
	var corners := PackedVector2Array([
		xform * rect.position,
		xform * (rect.position + Vector2(rect.size.x, 0.0)),
		xform * rect.end,
		xform * (rect.position + Vector2(0.0, rect.size.y)),
		xform * rect.position,
	])
	overlay.draw_polyline(corners, Color(1.0, 0.7, 0.2, 0.8), 1.0)

	for point in _handle_positions():
		overlay.draw_rect(Rect2(point - Vector2(GRAB, GRAB) * 0.5, Vector2(GRAB, GRAB)),
			Color(1.0, 0.7, 0.2, 1.0))


func _forward_canvas_gui_input(event: InputEvent) -> bool:
	if not is_instance_valid(_target):
		return false

	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_dragging = _handle_under(event.position)
			if _dragging >= 0:
				_from_size = _size()
				_from_position = _target.position
				return true
		elif _dragging >= 0:
			_commit()
			_dragging = -1
			return true

	if event is InputEventMouseMotion and _dragging >= 0:
		_drag_to(event.position, event.ctrl_pressed)
		return true

	return false


func _handle_under(at: Vector2) -> int:
	var points := _handle_positions()
	for i in range(points.size()):
		if points[i].distance_to(at) <= GRAB * 1.5:
			return i

	return -1


## Mueve el borde agarrado hasta el mouse, dejando el opuesto donde estaba.
func _drag_to(at: Vector2, free: bool) -> void:
	var local: Vector2 = _to_screen().affine_inverse() * at
	if not free:
		local = local.snappedf(SNAP)

	var anchor: Vector2 = HANDLES[_dragging]
	var rect := Rect2(-_from_size * 0.5, _from_size)
	# El ancla es la esquina opuesta a la manija; las manijas de borde solo mueven
	# un eje, y eso sale de que su fracción sea 0.5 en el otro.
	var fixed := rect.position + rect.size * (Vector2.ONE - anchor)

	var moved := rect
	if not is_equal_approx(anchor.x, 0.5):
		moved.position.x = minf(local.x, fixed.x)
		moved.size.x = absf(local.x - fixed.x)

	if not is_equal_approx(anchor.y, 0.5):
		moved.position.y = minf(local.y, fixed.y)
		moved.size.y = absf(local.y - fixed.y)

	# Nunca por debajo de un píxel: un bloque de lado cero no choca contra nada, no
	# se ve, y deja de tener manijas con las que recuperarlo.
	moved.size = moved.size.maxf(1.0)

	# El bloque está centrado en su origen, así que crecer de un solo lado corre el
	# centro a la mitad de lo que creció. Sin esto la pieza se escapa del mouse.
	_target.position = _from_position + _target.transform.basis_xform(
		moved.position + moved.size * 0.5)
	_target.size = moved.size
	update_overlays()


## Deja el cambio en el historial como una sola acción.
##
## Se hace al soltar y no en cada cuadro de arrastre: si no, un solo estirón deja
## cien pasos de deshacer y Ctrl+Z se vuelve inservible.
func _commit() -> void:
	var to_size := _size()
	var to_position := _target.position
	if to_size == _from_size and to_position == _from_position:
		return

	var undo := get_undo_redo()
	undo.create_action("Estirar pieza")
	undo.add_do_property(_target, "size", to_size)
	undo.add_do_property(_target, "position", to_position)
	undo.add_undo_property(_target, "size", _from_size)
	undo.add_undo_property(_target, "position", _from_position)
	undo.commit_action(false)
