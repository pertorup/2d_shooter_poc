extends Label
## Leyenda de "HEADSHOT" que aparece un instante y se desvanece.
##
## La dispara el servidor, que es el único que sabe si el tiro entró por la
## cabeza, y solo hacia quien lo consiguió: mostrarla a todos con diez bots
## disparando sería un cartel permanente.

## Golpe corto de entrada y desvanecido largo: aparecer rápido es lo que la hace
## sentir como una recompensa, y salir despacio evita el parpadeo.
const POP_IN: float = 0.09
const HOLD: float = 0.45
const FADE_OUT: float = 0.7

const POP_SCALE: float = 1.35

var _tween: Tween


func _ready() -> void:
	modulate.a = 0.0
	pivot_offset = size * 0.5


func show_headshot() -> void:
	# Un headshot puede pisar al anterior; sin cortar el tween previo los dos se
	# pelean por la opacidad y queda titilando.
	if _tween != null and _tween.is_running():
		_tween.kill()

	pivot_offset = size * 0.5
	modulate.a = 1.0
	scale = Vector2.ONE * POP_SCALE

	_tween = create_tween()
	_tween.set_parallel(false)
	_tween.tween_property(self, "scale", Vector2.ONE, POP_IN).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_interval(HOLD)
	_tween.tween_property(self, "modulate:a", 0.0, FADE_OUT).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
