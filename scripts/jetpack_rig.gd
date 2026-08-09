extends Node2D
## La mochila que el personaje lleva puesta, con su fuego.
##
## Cuelga del slot "back" del rig, que ya está ubicado y con el z_index puesto
## para quedar detrás del torso. Se instancia al levantar el jetpack y se saca al
## perderlo: el personaje no se entera de nada más que eso.
##
## Es presentación pura. El combustible, el empuje y quién puede volar los
## resuelve la simulación en player.gd; acá solo se prende y se apaga el fuego.

const BODY: Color = Color(0.66, 0.68, 0.74)
const TRIM: Color = Color(1.0, 0.62, 0.25)

@onready var _flame: CPUParticles2D = $Flame


## Prende o apaga el fuego. Lo llama el rig en cada tick de red con el estado de
## la simulación; se filtra el valor repetido porque reiniciar un emisor cada
## tick corta las partículas que ya estaban vivas y el fuego titila.
func set_thrusting(thrusting: bool) -> void:
	if _flame == null or _flame.emitting == thrusting:
		return

	_flame.emitting = thrusting


func _draw() -> void:
	# Dos tanques pegados a la espalda y las toberas mirando abajo.
	draw_rect(Rect2(Vector2(-7, -9), Vector2(6, 17)), BODY)
	draw_rect(Rect2(Vector2(1, -9), Vector2(6, 17)), BODY)
	draw_rect(Rect2(Vector2(-7, -11), Vector2(14, 3)), TRIM)
	draw_rect(Rect2(Vector2(-5, 8), Vector2(3, 4)), TRIM)
	draw_rect(Rect2(Vector2(2, 8), Vector2(3, 4)), TRIM)
