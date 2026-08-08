extends RefCounted
## Disimulo de correcciones de red: cuánto se le miente al dibujo y por cuánto
## tiempo.
##
## netfox corrige de forma exacta e instantánea: recibe el estado, re-simula, y
## el personaje aparece en la posición nueva en ese mismo cuadro. Correcto, pero
## brutal a la vista. Acá el cuerpo simulado se corrige igual de rápido —los
## tiros y las colisiones usan la posición buena desde el primer instante— pero
## el dibujo se queda donde estaba y alcanza al cuerpo deslizándose.
##
## Está separado de player.gd por la misma razón que body_parts.gd: es
## aritmética pura, sin autoloads ni red, así que check_smoothing.gd puede
## probarla de verdad en vez de reimplementarla al lado y probar la copia.

## Con qué rapidez el dibujo alcanza al cuerpo. Lo bastante lento como para que
## no se lea como un salto, y lo bastante rápido como para que el dibujo no
## mienta sobre dónde está realmente el personaje: disuelve el desfasaje en unos
## 200 ms.
const SMOOTH_RATE: float = 14.0

## Techo del desfasaje, en píxeles. Vale para dos cosas distintas:
##
## 1. Una corrección **más grande** que esto no se disimula: se muestra tal cual.
##    Existe para no arrastrar el dibujo medio mapa en un respawn, que son saltos
##    de más de 1000 px. Estuvo en 140 y justo las correcciones más visibles —las
##    de ~200 px que produce una ráfaga de pérdida— quedaban afuera.
##
## 2. El desfasaje **acumulado** tampoco lo pasa. Sin esta segunda mitad las
##    correcciones se sumaban: llegan más rápido de lo que decae el suavizado, y
##    a 60 Hz eso tiende a unas 4,8 veces el tamaño de cada una. Con las de
##    193 px medidas en el WiFi del usuario da 927 px de dibujo atrasado, con la
##    cámara colgando de él. Se ve como el personaje trabado contra una pared.
const SNAP_LIMIT: float = 320.0


## Techo de velocidad con que el dibujo alcanza al cuerpo, en px/s.
##
## El decaimiento exponencial arranca moviendo el dibujo a `error * SMOOTH_RATE`
## px/s. Con los desfasajes chicos eso es imperceptible, pero con uno de 300 px
## —los que produce un pico de jitter— son **4200 px/s**: diez veces la velocidad
## máxima del personaje (420). El ojo no lee eso como "el personaje se acomoda",
## lo lee como un teletransporte, y es exactamente el "salto raro".
##
## Con el techo, un error de 300 px tarda 0,36 s en absorberse en vez de saltar,
## y mientras tanto el personaje se ve moviéndose rápido pero plausible.
##
## 900 es algo más del doble de la velocidad máxima. Más bajo se siente elástico
## (el dibujo tarda demasiado en decir la verdad sobre dónde está el cuerpo);
## más alto vuelve a leerse como salto.
const MAX_CATCHUP_SPEED: float = 900.0


## Cuánto queda del desfasaje después de [param delta] segundos.
##
## Exponencial para que no dependa de los FPS —dos máquinas a 60 y a 144 cuadros
## ven el dibujo alcanzar al cuerpo en el mismo tiempo real— pero con un techo de
## velocidad para que una corrección grande no se lea como un salto.
static func decay(error: Vector2, delta: float) -> Vector2:
	var next: Vector2 = error * exp(-SMOOTH_RATE * delta)

	# Cuánto se movería el dibujo en este cuadro, y cuánto se le permite.
	var step := error.length() - next.length()
	var cap := MAX_CATCHUP_SPEED * delta
	if step > cap:
		next = error - error.normalized() * cap

	# Por debajo de un décimo de píxel ya no se ve, y dejarlo en cero evita
	# arrastrar un residuo infinitesimal para siempre.
	return Vector2.ZERO if next.length_squared() < 0.01 else next


## Suma una corrección al desfasaje pendiente.
##
## [param correction] es cuánto se movió el cuerpo por la corrección; el dibujo
## se queda atrás exactamente eso.
static func absorb(error: Vector2, correction: Vector2) -> Vector2:
	if correction.length() > SNAP_LIMIT:
		# Demasiado grande para disimularla: se muestra el salto.
		return error

	return (error - correction).limit_length(SNAP_LIMIT)
