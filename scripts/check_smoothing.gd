extends SceneTree
## Verificación del disimulo de correcciones. Se corre con:
##   godot --headless --script res://scripts/check_smoothing.gd
##
## Comprueba que el desfasaje que se le aplica al dibujo tenga techo aunque las
## correcciones lleguen en ráfaga.
##
## Existe porque el techo estaba puesto sobre **cada corrección** y no sobre el
## total, y una ráfaga las sumaba: el dibujo se quedaba cientos de píxeles atrás
## del cuerpo, con la cámara colgando de él. Se veía como el personaje trabado
## contra una plataforma — un síntoma que no se parece en nada a su causa.
##
## No hace falta red para probarlo: la acumulación es aritmética del cliente.

const Smoothing := preload("res://scripts/correction_smoothing.gd")

## Ráfagas del tamaño medido sobre el WiFi real del usuario: hasta 193 px.
const BURSTS: Array[float] = [30.0, 60.0, 120.0, 193.0, 319.0]
const TICKS: int = 120
const DELTA: float = 1.0 / 60.0

var _failures: int = 0


func _initialize() -> void:
	print("SMOOTH_RATE = %.1f · SNAP_LIMIT = %.1f · ráfaga de %d ticks" % [
		Smoothing.SMOOTH_RATE, Smoothing.SNAP_LIMIT, TICKS
	])
	print("")

	for size in BURSTS:
		var real := _peak(size)
		print("  corrección de %6.1f px por tick -> desfasaje máximo %6.1f px" % [size, real])
		_check(
			real <= Smoothing.SNAP_LIMIT + 0.01,
			"con %.0f px por tick el desfasaje no pasa SNAP_LIMIT" % size
		)

	# Que el techo no haya roto lo que ya andaba.
	var suelta: Vector2 = Smoothing.absorb(Vector2.ZERO, Vector2(80.0, 0.0))
	_check(
		is_equal_approx(suelta.length(), 80.0),
		"una corrección suelta de 80 px se absorbe entera (%.1f)" % suelta.length()
	)

	# Una más grande que el techo no se disimula: se muestra el salto.
	var enorme: Vector2 = Smoothing.absorb(Vector2.ZERO, Vector2(1200.0, 0.0))
	_check(enorme.is_zero_approx(), "un respawn de 1200 px no se disimula (%.1f)" % enorme.length())

	# Y que siga decayendo a cero: un techo que no decae es peor que el problema.
	var resto := Vector2(Smoothing.SNAP_LIMIT, 0.0)
	for _tick in 90:
		resto = Smoothing.decay(resto, DELTA)
	_check(resto.is_zero_approx(), "el desfasaje decae a cero en 1,5 s (queda %.2f px)" % resto.length())

	# El dibujo nunca se mueve más rápido que el techo. Sin esto, absorber un
	# error de 300 px arranca a 4200 px/s y se lee como un teletransporte.
	print("")
	print("Velocidad del dibujo al absorber (techo %.0f px/s):" % Smoothing.MAX_CATCHUP_SPEED)
	for size in BURSTS:
		var error := Vector2(size, 0.0)
		var fastest := 0.0
		var frames := 0
		while not error.is_zero_approx() and frames < 600:
			var before := error.length()
			error = Smoothing.decay(error, DELTA)
			fastest = maxf(fastest, (before - error.length()) / DELTA)
			frames += 1

		print("  error de %6.1f px -> pico %7.1f px/s · absorbido en %.2f s" % [
			size, fastest, frames * DELTA
		])
		_check(
			fastest <= Smoothing.MAX_CATCHUP_SPEED + 1.0,
			"absorber %.0f px no supera el techo de velocidad" % size
		)

	print("")
	if _failures == 0:
		print("OK: el disimulo tiene techo")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)

	quit(1 if _failures > 0 else 0)


## Desfasaje máximo con una corrección de [param size] px en cada tick.
##
## Mismo orden que player.gd: primero decae en _process, después entra la
## corrección al cerrar el rollback.
func _peak(size: float) -> float:
	var error := Vector2.ZERO
	var peak := 0.0

	for _tick in TICKS:
		error = Smoothing.decay(error, DELTA)
		error = Smoothing.absorb(error, Vector2(size, 0.0))
		peak = maxf(peak, error.length())

	return peak


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
