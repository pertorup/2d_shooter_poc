extends RefCounted
class_name Locomotion
## El ciclo de movimiento del personaje: dónde va cada pie, cuánto baja el cuerpo
## y cuánto se sacude el arma, para una velocidad y un estado dados.
##
## [b]Es aritmética pura, igual que la IK y el retroceso.[/b] No toca nodos, no lee
## Input y no consulta el reloj: recibe el estado y devuelve una pose. Eso es lo que
## permite probar el ciclo en headless (check_locomotion.gd) —que un pie no se
## despegue del piso durante el apoyo es una cuenta, no una impresión— y lo que
## deja el archivo entero fuera del camino de la simulación.
##
## [b]El ciclo avanza con la velocidad, no con el reloj.[/b] La fase se integra a
## partir de la velocidad horizontal, que es estado replicado: por eso el mismo
## personaje corre igual en todas las pantallas sin que se replique un solo dato de
## animación, y por eso frenar detiene las piernas en el acto en vez de dejarlas
## pedaleando. Es el mismo argumento por el que el ciclo de la escalera sale de la
## altura del cuerpo (ver player_rig.gd).
##
## [b]Qué no hace.[/b] No mueve los brazos con el ciclo. El personaje corre con el
## arma en las manos —las dos manos, resueltas por IK sobre el arma— así que los
## brazos acompañan al arma y no al paso. Un run cycle con los brazos balanceándose
## sueltos sería más fácil de escribir y contradiría lo único que el personaje está
## haciendo todo el tiempo: apuntar.

const Parts := preload("res://scripts/body_parts.gd")

## Pose resultante. Es un objeto que se **reusa**: se crea uno por rig y se
## reescribe en cada tick.
##
## Devolver un Dictionary sería más corto y asignaría memoria una vez por jugador y
## por tick — con la partida llena, 660 diccionarios por segundo a la basura en una
## máquina que ya va justa. Es el mismo criterio que el catálogo de armas usa para
## no rearmar los cargadores en cada tick.
class Pose extends RefCounted:
	## Objetivo de cada pie, en el espacio de su cadera: +X adelante, +Y abajo.
	var front_foot: Vector2 = Vector2(0.0, Parts.LEG_REACH)
	var back_foot: Vector2 = Vector2(0.0, Parts.LEG_REACH)

	## Cuánto baja el cuerpo entero, en píxeles. Los pies ya vienen compensados.
	var body_drop: float = 0.0

	## Inclinación del torso, en radianes. Positivo se vuelca hacia adelante.
	var lean: float = 0.0

	## Sacudida del arma: desplazamiento en píxeles y desvío en radianes, los dos
	## sumados a lo que ya hace el apuntado.
	var weapon_offset: Vector2 = Vector2.ZERO
	var weapon_sway: float = 0.0


# ---------------------------------------------------------------------------
# Ritmo
# ---------------------------------------------------------------------------

## Cuánto avanza el personaje en un ciclo completo (dos pasos), caminando y
## corriendo, en píxeles.
##
## [b]De acá sale la cadencia, y hay una tensión real que no se puede esconder.[/b]
## El personaje mide 48 px y corre a 420 px/s: casi nueve alturas por segundo, más
## del doble de lo que corre una persona. A esa velocidad, o los pies patinan o las
## piernas se mueven tan rápido que se ven como un borrón. Con 110 px por ciclo son
## unos 3,8 ciclos por segundo a fondo —siete pasos y medio— que es lo más rápido
## que se sigue leyendo como una corrida.
const WALK_CYCLE: float = 46.0
const RUN_CYCLE: float = 110.0

## Por debajo de esta fracción de la velocidad máxima se considera quieto: el ciclo
## se detiene y las piernas vuelven a la pose de parado. Sin un umbral, el frenado
## por fricción deja el ciclo avanzando de a milésimas durante medio segundo.
const IDLE_RATIO: float = 0.06


## Cuánto avanza la fase con [param speed] durante [param delta].
##
## Devuelve vueltas de ciclo, no radianes: la fase se guarda en [0, 1) y así se
## puede envolver con `fposmod` sin arrastrar error.
static func phase_step(speed: float, top_speed: float, delta: float) -> float:
	var ratio := speed_ratio(speed, top_speed)
	if ratio < IDLE_RATIO:
		return 0.0

	return absf(speed) * delta / lerpf(WALK_CYCLE, RUN_CYCLE, ratio)


## Fracción de la velocidad máxima, en [0, 1]. Es el mando de todas las amplitudes:
## caminar y correr son el mismo ciclo con distinta escala, no dos animaciones.
static func speed_ratio(speed: float, top_speed: float) -> float:
	if top_speed <= 0.0:
		return 0.0

	return clampf(absf(speed) / top_speed, 0.0, 1.0)


# ---------------------------------------------------------------------------
# Ciclo de piernas
# ---------------------------------------------------------------------------

## Cuánto se adelanta y se atrasa el pie respecto de la cadera, a fondo.
##
## [b]Es chico y no es una elección estética: es el alcance de la pierna.[/b] La
## pierna mide 14,2 estirada y hay 14 de la cadera a la planta del pie, así que con
## el pie 6,5 adelante la distancia a cubrir ya es 15,4 — más de lo que la pierna
## puede. Lo que lo hace posible es que el cuerpo baja al mismo tiempo (ver
## [constant BODY_DIP]): esa es toda la relación entre las dos constantes, y por eso
## no se puede subir una sin la otra.
const STRIDE: float = 6.5

## Cuánto levanta el pie al llevarlo adelante, a fondo.
const FOOT_LIFT: float = 4.6

## Cuánto baja el cuerpo en los dos momentos del ciclo en que las dos piernas están
## abiertas, a fondo. Es lo que le permite al pie llegar al piso estirado, y es
## además de dónde sale la sensación de peso: un cuerpo que corre sin subir y bajar
## se ve deslizándose.
const BODY_DIP: float = 1.5

## Cuánto se vuelca el torso hacia adelante a fondo, en grados. Poco: el personaje
## está apuntando, no esprintando en línea recta.
const RUN_LEAN_DEGREES: float = 6.0


## Escribe en [param pose] el ciclo de carrera para [param phase] (vueltas, en
## [0, 1)) a [param ratio] de la velocidad máxima.
static func running(pose: Pose, phase: float, ratio: float) -> void:
	var cycle := fposmod(phase, 1.0)

	# [b]El cuerpo baja cuando las piernas están abiertas, no cuando están juntas.[/b]
	# La fase 0 es uno de los dos momentos de doble apoyo —un pie bien adelante y el
	# otro bien atrás— y ahí la cadera es lo más lejos que va a estar de los dos
	# pies: si el cuerpo no baja justo ahí, el pie de adelante le queda fuera de
	# alcance a la pierna y la IK lo deja corto, flotando sobre el piso. Estaba al
	# revés y lo encontró check_locomotion.gd, no el ojo: 15,44 de alcance pedido
	# contra 14,20 disponible.
	var dip := (1.0 + cos(cycle * TAU * 2.0)) * 0.5

	pose.body_drop = BODY_DIP * ratio * dip
	pose.lean = deg_to_rad(RUN_LEAN_DEGREES) * ratio

	pose.front_foot = _foot(cycle, ratio, pose.body_drop)
	# La otra pierna hace exactamente lo mismo medio ciclo después. Que sea el mismo
	# código y no una copia con los signos cambiados es lo que garantiza que las dos
	# piernas se muevan igual: un run cycle con las piernas asimétricas se nota
	# aunque no se sepa por qué.
	pose.back_foot = _foot(cycle + 0.5, ratio, pose.body_drop)

	# El arma acompaña el paso: baja cuando el cuerpo baja y se ladea un poco. Es lo
	# que hace que se lea "corriendo con el arma preparada" y no "corriendo con el
	# arma clavada en el aire".
	# Baja con el mismo `dip` que el cuerpo —si tuviera envolvente propia, el arma
	# subiría mientras el personaje baja— y se retrae un poco al mismo tiempo.
	pose.weapon_offset = Vector2(-0.7 * ratio * dip, 0.9 * ratio * dip)
	pose.weapon_sway = deg_to_rad(1.6) * ratio * sin(cycle * TAU)


## Dónde va un pie en [param cycle] de su propio ciclo.
##
## La primera mitad es apoyo: el pie está en el piso y se va **para atrás** a
## medida que el cuerpo avanza. La segunda es vuelo: vuelve adelante levantado.
##
## [b]Durante el apoyo el pie no se despega ni se desliza[/b]: su altura es
## exactamente la del piso —el alcance de la pierna menos lo que bajó el cuerpo— y
## su avance es lineal, que es lo que hace que la velocidad del pie contra el piso
## sea constante. Cualquier curva ahí se ve como patinaje.
static func _foot(cycle: float, ratio: float, body_drop: float) -> Vector2:
	var t := fposmod(cycle, 1.0)
	var ground := Parts.LEG_REACH - body_drop
	var reach := STRIDE * ratio

	if t < 0.5:
		# Apoyo: de adelante hacia atrás, linealmente.
		return Vector2(lerpf(reach, -reach, t * 2.0), ground)

	# Vuelo: vuelve adelante con una parábola de altura. El avance va suavizado en
	# los dos extremos porque el pie sale del piso y vuelve a él con velocidad
	# horizontal casi nula; lineal, se ve como una patada.
	var swing := (t - 0.5) * 2.0
	var eased := smoothstep(0.0, 1.0, swing)
	return Vector2(
		lerpf(-reach, reach, eased),
		ground - FOOT_LIFT * ratio * sin(swing * PI)
	)


# ---------------------------------------------------------------------------
# En el aire
# ---------------------------------------------------------------------------

## Velocidad vertical con la que la pose de salto llega a su extremo. Es del orden
## de la fuerza de salto: más arriba de eso ya no hay más pose que dar.
const AIR_REFERENCE: float = 700.0

## Subiendo: la pierna de adelante se recoge y la de atrás queda extendida atrás.
const JUMP_FRONT := Vector2(4.5, 8.0)
const JUMP_BACK := Vector2(-5.5, 10.5)

## Cayendo: las dos se estiran hacia el piso, abiertas, buscando el aterrizaje.
const FALL_FRONT := Vector2(4.0, 13.4)
const FALL_BACK := Vector2(-4.5, 12.4)

## Cuánto se vuelca el torso en el aire, en grados: hacia adelante al subir y un
## poco hacia atrás al caer.
const JUMP_LEAN_DEGREES: float = 9.0
const FALL_LEAN_DEGREES: float = -4.0


## Escribe en [param pose] la pose de salto o de caída según [param vertical]
## (px/s, negativo hacia arriba).
##
## [b]Es una pose continua y no dos animaciones.[/b] La velocidad vertical ya
## describe todo el salto —fuerte hacia arriba al despegar, cero en el vértice,
## creciente hacia abajo al caer— así que interpolar entre "recogido" y "estirado"
## con ese número da el salto entero, incluido el instante de flotación en el punto
## más alto. Y como la velocidad es estado replicado, un rival salta igual en todas
## las pantallas sin que viaje nada de animación.
static func airborne(pose: Pose, vertical: float) -> void:
	# -1 subiendo a tope, 0 en el vértice, +1 cayendo a tope.
	var rise := clampf(-vertical / AIR_REFERENCE, -1.0, 1.0)

	if rise > 0.0:
		pose.front_foot = FALL_FRONT.lerp(JUMP_FRONT, rise)
		pose.back_foot = FALL_BACK.lerp(JUMP_BACK, rise)
		pose.lean = deg_to_rad(JUMP_LEAN_DEGREES) * rise
	else:
		# Cayendo: de la pose de vértice a la de aterrizaje.
		var fall := -rise
		pose.front_foot = FALL_FRONT
		pose.back_foot = FALL_BACK
		pose.lean = deg_to_rad(FALL_LEAN_DEGREES) * fall

	pose.body_drop = 0.0
	pose.weapon_offset = Vector2.ZERO
	pose.weapon_sway = 0.0


## Pose de parado: los dos pies bajo su cadera y el cuerpo sin bajar.
static func standing(pose: Pose) -> void:
	pose.front_foot = Vector2(0.0, Parts.LEG_REACH)
	pose.back_foot = Vector2(0.0, Parts.LEG_REACH)
	pose.body_drop = 0.0
	pose.lean = 0.0
	pose.weapon_offset = Vector2.ZERO
	pose.weapon_sway = 0.0


# ---------------------------------------------------------------------------
# Aterrizaje
# ---------------------------------------------------------------------------

## Cuánto se hunde el cuerpo al tocar el piso y cuánto tarda en recuperarse.
##
## Es lo único de todo el archivo que depende del reloj y no del estado, porque es
## una reacción a un evento y no una pose: el golpe existe en el instante en que se
## toca el piso y se va solo. Corre en cada máquina por su cuenta —el contacto con
## el piso se deriva del estado replicado, así que todas lo ven en el mismo tick— y
## si una se lo perdiera, lo único que pasa es que ese aterrizaje no se amortigua.
const LANDING_DIP: float = 3.2
const LANDING_TIME: float = 0.20


## Cuánto se hunde el cuerpo a los [param elapsed] segundos de aterrizar, con la
## velocidad de impacto [param impact].
##
## Sube de golpe y vuelve despacio, que es como se lee un amortiguador. Al revés
## —subir despacio— se lee como que el personaje se agacha por su cuenta.
static func landing_dip(elapsed: float, impact: float) -> float:
	if elapsed >= LANDING_TIME or elapsed < 0.0:
		return 0.0

	var force := clampf(impact / AIR_REFERENCE, 0.0, 1.0)
	var left := 1.0 - elapsed / LANDING_TIME
	return LANDING_DIP * force * left * left
