extends Camera2D
## Cámara del jugador, con temblor.
##
## Consume un [ScreenShake] —que es solo la descripción del golpe— y lo va
## gastando. Todo el estado del temblor en curso vive acá y no en el recurso, así
## que el mismo preset puede estar sonando en dos cámaras a la vez.
##
## [b]Se escribe `offset` y nada más.[/b] La posición de la cámara la manda el
## personaje y el suavizado la manda Godot; `offset` es el único canal que no le
## pisa nada a ninguno de los dos, así que el temblor no puede sacar la cámara de
## los límites del mapa ni pelearse con `reset_smoothing()` al morir.
##
## Es puramente local: no viaja por red y no entra en la simulación.

## Temblor en curso, o null si la cámara está quieta.
var _shake: ScreenShake = null
var _elapsed: float = 0.0

## Cuánto de ese temblor le toca a esta cámara, según a qué distancia ocurrió.
var _strength: float = 0.0

## Desfase de esta reproducción, para que dos golpes seguidos no arranquen
## sacudiendo para el mismo lado.
var _phase: float = 0.0


func _ready() -> void:
	# Sin nada que temblar no hay nada que procesar: se prende al pedir un temblor
	# y se apaga al terminarlo. Esto corre por jugador, y en una partida llena son
	# once cámaras de las que solo una está encendida.
	set_process(false)


## Sacude la cámara con [param shake], al [param strength] que le corresponda
## (1.0 es el golpe entero, 0 no se siente).
##
## [b]Los temblores no se suman: gana el más fuerte de los que estén vivos.[/b] Tres
## cohetes en dos segundos sumados dan una pantalla que no se puede leer, y encima
## el jugador no distingue tres golpes de uno grande. Comparar contra lo que queda
## del actual —y no contra su valor inicial— es lo que deja que un golpe nuevo tome
## el relevo cuando el anterior ya se está apagando.
func play(shake: ScreenShake, strength: float) -> void:
	if shake == null or strength <= 0.0:
		return

	if strength <= _remaining():
		return

	_shake = shake
	_strength = minf(strength, 1.0)
	_elapsed = 0.0
	_phase = randf() * TAU
	set_process(true)


## Cuánto queda del temblor en curso, en la misma escala que [param strength].
func _remaining() -> float:
	if _shake == null:
		return 0.0

	var left := clampf(1.0 - _elapsed / maxf(0.001, _shake.duration), 0.0, 1.0)
	return _strength * left


func _process(delta: float) -> void:
	_elapsed += delta

	if _shake == null or _elapsed >= _shake.duration:
		_shake = null
		offset = Vector2.ZERO
		set_process(false)
		return

	offset = _shake.offset_at(_elapsed, _phase) * _strength
