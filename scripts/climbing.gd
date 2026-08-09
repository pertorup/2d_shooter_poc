extends RefCounted
## Reglas de agarre y recorrido de una escalera.
##
## Es geometría pura contra rectángulos, sin física y sin nodos, por dos razones.
## Una es que check_ladders.gd pueda probarla de verdad. La otra es más
## importante: esto corre adentro de `_rollback_tick`, y ahí **nada puede
## depender de estado que el rollback no restaure**. Una consulta al servidor de
## física (`Area2D.overlaps_body`) contesta con el resultado del último frame
## simulado, no del tick que se está rehaciendo — el mismo problema que ya obligó
## a reemplazar `is_on_floor()` por `test_move()`. Un rectángulo estático y una
## posición dan siempre lo mismo.
##
## [b]La escalera no colisiona.[/b] Es una zona, no un cuerpo: por eso se puede
## pasar corriendo por delante sin engancharse, que es lo que se pidió.

## Margen para que un píxel de diferencia no decida un agarre. Sin él, quedarse
## parado justo en el borde hace que la escalera se agarre y se suelte sola.
const EPS: float = 2.0


## Índice de la escalera que contiene [param center], o -1 si no hay ninguna.
##
## Alcanza con el centro del cuerpo: las zonas son más anchas que el personaje,
## así que probar la caja entera solo agregaría agarres desde afuera.
static func ladder_at(ladders: Array[Rect2], center: Vector2) -> int:
	for i in ladders.size():
		if ladders[i].has_point(center):
			return i

	return -1


## Si desde [param center] tiene sentido agarrarse **para subir**.
##
## Pide que quede escalera por encima de la cabeza por más de un cuerpo entero.
## Ese margen es el que resuelve el conflicto entre subir y saltar: W es la misma
## tecla para las dos cosas, así que parado arriba del todo —donde ya no queda
## nada que subir— la respuesta tiene que ser que no, y el jugador salta como en
## cualquier otro lado. Al pie de la escalera, en cambio, sobra escalera arriba y
## W sube.
static func can_climb_up(rect: Rect2, center: Vector2, half_height: float) -> bool:
	return center.y - half_height > rect.position.y + half_height * 2.0 + EPS


## Lo mismo para bajar, con el criterio espejado: tiene que quedar escalera por
## debajo de los pies. Parado en el piso al pie de la escalera, S agacha; parado
## arriba, S baja.
static func can_climb_down(rect: Rect2, center: Vector2, half_height: float) -> bool:
	return center.y + half_height < rect.end.y - EPS


## Hasta dónde se puede llegar por la escalera, arriba y abajo.
##
## Arriba deja los pies un poco por encima de la superficie a la que lleva, no
## justo al ras: al soltarse hacia el costado el personaje cae mientras se
## desplaza, y sin esa luz aterrizaba contra el canto de la plataforma en vez de
## encima. La cuenta está en el largo de la zona, no acá: ver `ladder.gd`.
static func clamp_y(rect: Rect2, y: float, half_height: float) -> float:
	return clampf(y, rect.position.y + half_height, rect.end.y - half_height)


## Si [param y] ya está en el extremo de abajo de la escalera.
static func at_bottom(rect: Rect2, y: float, half_height: float) -> bool:
	return y >= rect.end.y - half_height - 0.5
