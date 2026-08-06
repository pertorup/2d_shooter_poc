@tool
class_name RigSlot
extends Node2D
## Enganche: un punto del cuerpo donde se cuelga algo que no forma parte del
## cuerpo. Casco, gorro, mochila, jetpack, chaleco, arma.
##
## Está vacío a propósito. Un slot vacío no dibuja nada y no cuesta nada, y ese
## es el punto: la posición y la orientación de cada enganche quedan resueltas y
## versionadas hoy, mientras todavía son baratas de mover, para que el día que
## haya contenido sea `slot.attach(escena)` y nada más.
##
## La diferencia con un [BodyPart] es de propiedad: una parte del cuerpo la
## define el personaje, lo que cuelga de un slot lo define el inventario. Por eso
## lo que se instancia acá es una escena independiente y no un sprite suelto —
## puede traer su propio AnimationPlayer, sus partículas o su lógica sin que el
## personaje se entere.

## Nombre por el que se pide este enganche desde afuera ("head", "back",
## "weapon"). Se busca por id y no por ruta para que mover el nodo dentro del
## rig no rompa a quien lo usa.
@export var slot_id: StringName = &""

## Lo que hay colgado ahora, o null.
var _current: Node = null


## Reemplaza el contenido del slot. Devuelve lo instanciado, o null si se pasó
## null (que equivale a vaciarlo).
func attach(scene: PackedScene) -> Node:
	clear()

	if scene == null:
		return null

	_current = scene.instantiate()
	add_child(_current)
	return _current


## Cuelga un nodo ya construido. Lo usa el placeholder del arma, que no viene de
## una escena.
func attach_node(node: Node) -> void:
	clear()

	if node == null:
		return

	_current = node
	add_child(node)


func clear() -> void:
	if _current == null:
		return

	# free() y no queue_free(): si en el mismo frame se equipa otra cosa, el
	# nodo viejo todavía estaría en el árbol y habría dos sombreros puestos.
	_current.get_parent().remove_child(_current)
	_current.free()
	_current = null


func current() -> Node:
	return _current


func is_empty() -> bool:
	return _current == null
