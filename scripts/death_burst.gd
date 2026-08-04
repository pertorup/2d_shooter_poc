extends GPUParticles2D
## Estallido de partículas al morir un personaje.
##
## Es puro adorno: no colisiona, no avisa a nadie y se borra solo. Lo dispara el
## servidor por RPC y lo dibuja cada cliente, así que no puede afectar a la
## simulación aunque falle.

const Rig := preload("res://scripts/player_rig.gd")

## Margen sobre la vida de las partículas antes de borrarse, para no cortar el
## estallido a mitad de camino.
const CLEANUP_MARGIN: float = 0.4


func _ready() -> void:
	# La misma textura blanca de 1x1 que usan las partes del personaje: sin
	# textura, GPUParticles2D no dibuja nada.
	texture = Rig.blank_texture()
	emitting = true

	await get_tree().create_timer(lifetime + CLEANUP_MARGIN).timeout
	queue_free()


## Tiñe el estallido con el color del que murió, para saber a quién reventaron.
func set_tint(color: Color) -> void:
	modulate = color
