extends GPUParticles2D
## Estallido de partículas al morir un personaje.
##
## Es puro adorno: no colisiona, no avisa a nadie y se borra solo. Lo dispara el
## servidor por RPC y lo dibuja cada cliente, así que no puede afectar a la
## simulación aunque falle.

const Rig := preload("res://scripts/player_rig.gd")
const Chispas := preload("res://scripts/efectos/chispas.gd")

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
	if not Chispas.has_room():
		return

	# Los pedazos del equipo, en su color, y los del metal que llevaba encima.
	for ramp: PackedColorArray in [
		PackedColorArray([Color.WHITE, color, color, color.darkened(0.45)]),
		PackedColorArray([Color(0.75, 0.8, 0.84), Color(0.42, 0.48, 0.54), Color(0.2, 0.24, 0.28)]),
	]:
		var bits := Chispas.new()
		bits.ramp = ramp
		bits.life = 1.0
		bits.streak = 0.0
		bits.gravity = 900.0
		add_sibling(bits)
		bits.global_position = global_position
		bits.z_index = 95
		bits.burst(20, Vector2.UP, 4.6, 80.0, 420.0, 0.6)
