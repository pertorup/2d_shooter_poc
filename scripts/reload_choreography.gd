extends RefCounted
class_name ReloadChoreography
## Coreografía de recarga: en qué pose está el arma en cada instante de una
## recarga, y en qué instante ocurre cada golpe.
##
## [b]Es aritmética pura y por eso está en su propio archivo.[/b] No toca nodos, no
## sabe que existe un rig y no depende del reloj: recibe cuánto de la recarga ya
## pasó y devuelve una pose. Igual que [Locomotion] y [LimbIK], se puede ejercitar
## en headless (check_reload.gd) en vez de mirarla y opinar.
##
## [b]No entra en la simulación.[/b] Es dibujo, y del dibujo del cuerpo, no del
## arma que decide de dónde sale la bala. Nada de acá viaja por red y nada de acá
## puede cambiar una munición: lo único que se le pregunta a la simulación es
## cuánto falta para que termine la etapa en curso, que ya es un entero de ticks
## que todas las máquinas calculan igual (ver weapon_state.gd). De ahí sale que la
## recarga de un rival se vea igual en todas las pantallas **sin replicar un solo
## dato de animación** — el mismo argumento que la locomoción.
##
## [b]Por qué etapas discretas y no una curva.[/b] Una recarga que baja el arma y
## la sube otra vez es una recarga genérica: se lee como "está ocupado" y nada
## más. Lo que hace que una se sienta distinta de otra son los golpes —el cargador
## que sale, el que entra, la corredera, el bombeo— y esos son instantes, no una
## interpolación. Teniéndolos como datos con nombre, cada uno es además el lugar
## donde después se cuelga un sonido y un prop sin volver a tocar la pose.

const Parts := preload("res://scripts/body_parts.gd")

## Nombres de los golpes. Son [StringName] y no una enumeración porque salen del
## archivo de configuración y viajan a quien escuche los eventos: un nombre se
## puede leer en un log, un 3 no.
const MAG_OUT := &"mag_out"
## Bajar el arma. Es el arranque de las recargas que no tienen un cargador que
## soltar: el lanzacohetes descuelga el tubo del hombro y no expulsa nada.
const LOWER := &"lower"
const REACH := &"reach"
const MAG_IN := &"mag_in"
const SLAP := &"slap"
const SLIDE := &"slide"
const BOLT := &"bolt"
const SHELL_GRAB := &"shell_grab"
const SHELL_IN := &"shell_in"
const PUMP_BACK := &"pump_back"
const PUMP_FORWARD := &"pump_forward"
const TUBE_LOAD := &"tube_load"
const TUBE_SEAT := &"tube_seat"
const SETTLE := &"settle"

## Los golpes que son un impacto y no un movimiento.
##
## [b]Vive acá y no en quien la consume.[/b] Es una propiedad de los golpes —cuáles
## tienen una pieza metálica llegando al final de su recorrido y cuáles son la mano
## moviéndose— así que su lugar es al lado de los nombres. Escrita en el personaje,
## como estaba, un `pump_fordward` mal tipeado no era un error de compilación sino un
## temblor que no ocurre nunca; y las pruebas tenían que cargar el personaje entero
## —con la red y todo— para leer una lista de strings.
##
## La usan la cámara, para decidir qué sacude, y check_audio.gd, para exigirle a
## esos sonidos más cuerpo y más nivel que a un roce de tela.
const IMPACTS: Array[StringName] = [
	MAG_IN, SLAP, SLIDE, BOLT, SHELL_IN, PUMP_FORWARD, TUBE_SEAT,
]

## Cuánto dura la sacudida de un golpe, en segundos.
##
## Va en segundos y no en fracción de la recarga a propósito: un chasquido de
## corredera dura lo mismo en la pistola que en el lanzacohetes. Medido en
## fracción, la recarga de 2,5 s del cohete lo estiraría a un temblor de medio
## segundo, que ya no se lee como un golpe.
const JOLT_SECONDS: float = 0.09

## Un instante de la coreografía. La pose sale de interpolar entre dos de estos.
##
## [b]Los campos son escalas, no medidas.[/b] `dip` y `pull` son fracciones de lo
## que cada arma declara en su catálogo (`reload_dip_degrees`, `reload_pull`), así
## que la misma coreografía sirve para un arma liviana y para una pesada, y
## ajustar cuánto se hunde un arma es cambiar un número del catálogo y no tocar
## esta tabla.
##
##   at    cuándo, como fracción de la etapa de recarga [0, 1)
##   beat  nombre del golpe, o vacío si es solo un paso de la pose
##   dip   cuánto baja el caño
##   pull  cuánto se acerca el arma al cuerpo
##   hand  dónde va la mano de apoyo, en coordenadas del cuerpo (ver body_parts.gd)
##   grip  cuánto se despega la mano del guardamanos: 1 la manda a `hand`, 0 la
##         deja donde la dejaría el apuntado normal
##   jolt  sacudida seca al pasar por acá, como fracción extra de `dip`
static func _key(
	at: float, beat: StringName, dip: float, pull: float,
	hand: Vector2, grip: float, jolt: float = 0.0
) -> Dictionary:
	return {
		"at": at, "beat": beat, "dip": dip, "pull": pull,
		"hand": hand, "grip": grip, "jolt": jolt,
	}


## Las coreografías, por estilo. El arma elige la suya con `reload_style`.
##
## [b]Acá viven las formas; en el catálogo, los números.[/b] El estilo dice qué
## gestos tiene la recarga y en qué orden —eso es una decisión de animación y no
## de balance— y el catálogo dice cuánto tarda, cuánto se hunde y si tira
## cargador. Así se puede rebalancear un arma desde `game_config.json` sin
## recompilar, que es la regla del proyecto, sin que eso implique poder editar
## una coreografía a mano en un JSON, que sería un formato horrible para esto.
##
## [b]La cola es implícita.[/b] Después del último instante, la pose vuelve sola a
## reposo —arma en la mira, mano en el guardamanos— entre `at` y 1.0. Por eso
## ningún estilo declara un instante en 1.0: el final es el arma lista.
##
## Se arma una sola vez y queda cacheada: esto se consulta una vez por cuadro y
## por personaje, y rearmar la tabla ahí serían miles de diccionarios por segundo
## tirados a la basura. No puede ser una constante porque los instantes se
## construyen con una función, y un `const` en GDScript solo admite literales.
static var _styles: Dictionary = {}


static func styles() -> Dictionary:
	if _styles.is_empty():
		_styles = _build_styles()

	return _styles


static func _build_styles() -> Dictionary:
	return {
		# --- Pistola ---------------------------------------------------------
		# La recarga más rápida del catálogo y la única que se lee entera en 0,8 s.
		#
		# [b]El estilo base es el táctico: sin corredera.[/b] Quedaba una corredera
		# en cada recarga, incluidas las que se hacen con bala en recámara, y eso
		# está mal: si el arma nunca se trabó, no hay nada que montar. El gesto
		# ahora vive solo en la variante de cargador vacío, que es cuando ocurre.
		&"pistol": {
			"keys": [
				_key(0.00, MAG_OUT, 1.00, 1.00, Parts.MAG_WELL, 1.0),
				_key(0.24, REACH, 1.00, 1.00, Parts.POUCH, 1.0),
				_key(0.56, MAG_IN, 0.95, 0.95, Parts.MAG_WELL, 1.0, 0.40),
				_key(0.80, SETTLE, 0.25, 0.30, Parts.MAG_WELL, 0.30),
			],
		},
		# Pistola en seco: lo mismo, más la corredera. La mano sube del cargador a
		# la corredera y de ahí suelta, que es el gesto que se ve en un arma que se
		# quedó abierta.
		&"pistol_empty": {
			"keys": [
				_key(0.00, MAG_OUT, 1.00, 1.00, Parts.MAG_WELL, 1.0),
				_key(0.22, REACH, 1.00, 1.00, Parts.POUCH, 1.0),
				_key(0.48, MAG_IN, 0.95, 0.95, Parts.MAG_WELL, 1.0, 0.35),
				_key(0.66, SLIDE, 0.70, 0.80, Parts.CHARGE_HANDLE, 1.0, 0.50),
				_key(0.84, SETTLE, 0.25, 0.30, Parts.CHARGE_HANDLE, 0.30),
			],
		},
		# --- SMG -------------------------------------------------------------
		# Cargador largo y palmada para asentarlo. Es la misma familia de gestos
		# que la pistola pero con un golpe más y 0,4 s más de recarga: se tiene que
		# sentir el arma más torpe, no solo la más lenta.
		&"smg": {
			"keys": [
				_key(0.00, MAG_OUT, 1.00, 1.00, Parts.MAG_WELL, 1.0),
				_key(0.22, REACH, 1.05, 1.05, Parts.POUCH, 1.0),
				_key(0.52, MAG_IN, 1.00, 1.00, Parts.MAG_WELL, 1.0, 0.30),
				_key(0.68, SLAP, 1.00, 1.00, Parts.MAG_WELL, 1.0, 0.60),
				_key(0.86, SETTLE, 0.20, 0.25, Parts.MAG_WELL, 0.25),
			],
		},
		# SMG en seco: la palmada y **después** el cerrojo. Dos golpes pegados, que
		# es lo que la hace la recarga más aparatosa de las tres de cargador.
		&"smg_empty": {
			"keys": [
				_key(0.00, MAG_OUT, 1.00, 1.00, Parts.MAG_WELL, 1.0),
				_key(0.20, REACH, 1.05, 1.05, Parts.POUCH, 1.0),
				_key(0.46, MAG_IN, 1.00, 1.00, Parts.MAG_WELL, 1.0, 0.30),
				_key(0.60, SLAP, 1.00, 1.00, Parts.MAG_WELL, 1.0, 0.60),
				_key(0.74, BOLT, 0.75, 0.80, Parts.CHARGE_HANDLE, 1.0, 0.55),
				_key(0.88, SETTLE, 0.20, 0.25, Parts.CHARGE_HANDLE, 0.25),
			],
		},
		# --- Rifle -----------------------------------------------------------
		# La más pesada con cargador: los mismos gestos que la SMG, más separados y
		# con el hundimiento más grande de las tres.
		&"rifle": {
			"keys": [
				_key(0.00, MAG_OUT, 1.00, 1.00, Parts.MAG_WELL, 1.0),
				_key(0.26, REACH, 1.05, 1.05, Parts.POUCH, 1.0),
				_key(0.56, MAG_IN, 1.00, 1.00, Parts.MAG_WELL, 1.0, 0.35),
				_key(0.72, SLAP, 1.00, 1.00, Parts.MAG_WELL, 1.0, 0.55),
				_key(0.88, SETTLE, 0.20, 0.25, Parts.MAG_WELL, 0.25),
			],
		},
		# Rifle en seco: cierra con el cerrojo, que es el golpe más fuerte que tiene
		# una recarga en este catálogo.
		&"rifle_empty": {
			"keys": [
				_key(0.00, MAG_OUT, 1.00, 1.00, Parts.MAG_WELL, 1.0),
				_key(0.24, REACH, 1.05, 1.05, Parts.POUCH, 1.0),
				_key(0.52, MAG_IN, 1.00, 1.00, Parts.MAG_WELL, 1.0, 0.35),
				_key(0.66, SLAP, 1.00, 1.00, Parts.MAG_WELL, 1.0, 0.55),
				_key(0.80, BOLT, 0.75, 0.80, Parts.CHARGE_HANDLE, 1.0, 0.60),
				_key(0.90, SETTLE, 0.20, 0.25, Parts.CHARGE_HANDLE, 0.25),
			],
		},
		# Escopeta, cartucho del medio. Ciclo corto —0,33 s— que se repite: mano
		# al cinturón, cartucho a la portilla, y vuelta.
		#
		# `loop` es lo que hace que no suba el arma entre cartucho y cartucho: la
		# cola vuelve al primer instante en vez de a reposo. Sin eso, sostener R
		# se vería como el arma golpeando hacia arriba seis veces.
		&"shell": {
			"loop": true,
			"keys": [
				_key(0.00, SHELL_GRAB, 1.00, 0.80, Parts.POUCH, 1.0),
				_key(0.45, SHELL_IN, 1.00, 0.85, Parts.LOADING_PORT, 1.0, 0.40),
				_key(0.75, &"", 0.95, 0.80, Parts.POUCH, 0.85),
			],
		},
		# Escopeta, último cartucho. Igual que el anterior y termina bombeando,
		# que es el gesto que cierra la recarga y el que le da el peso.
		#
		# El bombeo es hoy solo visual: nada impide disparar antes de que termine.
		# Cuando sea una etapa de la simulación —un tiro que no sale hasta que el
		# arma esté montada— es acá donde ya está el gesto.
		&"shell_last": {
			"keys": [
				_key(0.00, SHELL_GRAB, 1.00, 0.80, Parts.POUCH, 1.0),
				_key(0.34, SHELL_IN, 1.00, 0.85, Parts.LOADING_PORT, 1.0, 0.40),
				_key(0.56, PUMP_BACK, 1.10, 1.20, Parts.PUMP_BACK, 1.0, 0.35),
				_key(0.74, PUMP_FORWARD, 1.00, 0.90, Parts.PUMP_FORWARD, 1.0, 0.70),
				_key(0.90, SETTLE, 0.20, 0.25, Parts.PUMP_FORWARD, 0.25),
			],
		},
		# Lanzacohetes: 2,5 s y el gesto más grande. El arma baja del hombro, la
		# mano va a buscar el cohete, lo entra por atrás y lo asienta.
		#
		# Es la única recarga del catálogo que se siente como una operación y no
		# como un movimiento, y tiene que ser así: es lo que se paga por errar un
		# tiro que hace 45 + 70.
		&"tube": {
			"keys": [
				_key(0.00, LOWER, 1.00, 1.00, Parts.TUBE_MOUTH, 0.5),
				_key(0.18, REACH, 1.05, 1.05, Parts.POUCH, 1.0),
				_key(0.48, TUBE_LOAD, 1.00, 1.00, Parts.TUBE_MOUTH, 1.0, 0.25),
				_key(0.66, TUBE_SEAT, 1.00, 1.00, Parts.TUBE_MOUTH, 1.0, 0.60),
				_key(0.82, &"", 0.50, 0.50, Parts.PUMP_BACK, 0.60, 0.20),
				_key(0.93, SETTLE, 0.15, 0.20, Parts.PUMP_BACK, 0.20),
			],
		},
		# Lanzallamas: desenrosca el tanque vacío, busca el otro y lo asienta.
		&"tank": {
			"keys": [
				_key(0.00, LOWER, 1.00, 1.00, Parts.MAG_WELL, 0.8),
				_key(0.14, MAG_OUT, 1.00, 1.00, Parts.MAG_WELL, 1.0, 0.25),
				_key(0.30, REACH, 1.05, 1.05, Parts.POUCH, 1.0),
				_key(0.58, TUBE_LOAD, 1.00, 1.00, Parts.MAG_WELL, 1.0, 0.25),
				_key(0.74, TUBE_SEAT, 1.00, 1.00, Parts.MAG_WELL, 1.0, 0.60),
				_key(0.92, SETTLE, 0.15, 0.20, Parts.MAG_WELL, 0.20),
			],
		},
	}


## La pose de un instante. Es un objeto que se reescribe y no uno nuevo por
## cuadro: esto se muestrea una vez por cuadro y por personaje, y en una partida
## llena eso son cientos de asignaciones por segundo tiradas a la basura. Es el
## mismo motivo por el que [Locomotion.Pose] existe.
class Motion extends RefCounted:
	## Cuánto baja el caño y cuánto se acerca el arma al cuerpo, como fracción de
	## lo que declara el arma. `dip` puede pasar de 1 por la sacudida de un golpe.
	var dip: float = 0.0
	var pull: float = 0.0

	## Dónde va la mano de apoyo y cuánto pesa ese destino contra el guardamanos.
	var hand: Vector2 = Vector2.ZERO
	var grip: float = 0.0

	func clear() -> void:
		dip = 0.0
		pull = 0.0
		hand = Vector2.ZERO
		grip = 0.0


## Sufijos de las dos variantes que puede tener un estilo.
##
## [b]El estilo base es el caso normal y las variantes son las excepciones.[/b] Un
## estilo sin variantes no declara nada y no se rompe: si el sufijo no está en la
## tabla, se usa el base. Eso es lo que permite que el lanzacohetes no declare
## variante de cargador vacío —su cargador es de una sola bala, así que toda
## recarga es en seco y la distinción no existe— sin un caso especial en el código.
const EMPTY_SUFFIX: String = "_empty"
const LAST_SUFFIX: String = "_last"


## Qué estilo le toca a la etapa que arranca.
##
## [param last] es si esta es la última etapa, que solo significa algo en las
## armas que cargan de a una: la escopeta termina bombeando y los cartuchos del
## medio no.
##
## [param empty] es si el arma se quedó sin balas. Es lo que decide si hay
## corredera o cerrojo: montar un arma que nunca se trabó no tiene sentido, así que
## ese gesto vive solo en la variante `_empty`. Es la diferencia que hace que la
## misma arma tenga dos recargas distintas según cómo se llegó a ellas — y la que
## le empieza a dar sentido a recargar antes de quedarse en seco.
##
## Las dos variantes son excluyentes en la práctica: la de cargador vacío es de las
## armas de cargador y la de última etapa es de las que cargan de a una.
static func stage_style(def: Dictionary, last: bool, empty: bool) -> StringName:
	var style := StringName(str(def.get("reload_style", "pistol")))

	if def.get("reload_per_shell", false):
		return _variant(style, LAST_SUFFIX) if last else style

	return _variant(style, EMPTY_SUFFIX) if empty else style


## El estilo [param style] con [param suffix], o el base si esa variante no está
## declarada.
static func _variant(style: StringName, suffix: String) -> StringName:
	var variant := StringName(str(style) + suffix)
	return variant if styles().has(variant) else style


## La pose en [param progress] de la etapa, con la sacudida de los golpes
## incluida. Escribe sobre [param out] y no devuelve nada nuevo.
##
## [param stage_seconds] es cuánto dura la etapa de verdad. Solo se usa para que
## la sacudida de un golpe dure lo mismo en un arma rápida y en una lenta.
static func sample(
	out: Motion, style: StringName, progress: float, stage_seconds: float
) -> void:
	out.clear()

	var table := styles()
	var shape: Dictionary = table.get(style, {})
	var keys: Array = shape.get("keys", [])
	if keys.is_empty():
		return

	var p := clampf(progress, 0.0, 1.0)
	var loops: bool = shape.get("loop", false)

	# En qué tramo cae. Se busca hacia atrás porque el caso normal es estar en el
	# último tramo o cerca, y así se sale en una o dos vueltas.
	var index := keys.size() - 1
	while index > 0 and p < float(keys[index]["at"]):
		index -= 1

	var from: Dictionary = keys[index]
	# El destino del último tramo es reposo —arma en la mira, mano libre— salvo
	# que el estilo dé la vuelta, y ahí vuelve al primer instante para que el
	# ciclo siguiente arranque donde este terminó.
	var to: Dictionary = _rest(from)
	if index + 1 < keys.size():
		to = keys[index + 1]
	elif loops:
		to = keys[0]

	var span := maxf(0.0001, float(to["at"]) - float(from["at"]))
	if index + 1 >= keys.size():
		# La cola no tiene un `at` de destino: llega a 1.0.
		span = maxf(0.0001, 1.0 - float(from["at"]))

	var u := smoothstep(0.0, 1.0, clampf((p - float(from["at"])) / span, 0.0, 1.0))

	out.dip = lerpf(float(from["dip"]), float(to["dip"]), u)
	out.pull = lerpf(float(from["pull"]), float(to["pull"]), u)
	out.grip = lerpf(float(from["grip"]), float(to["grip"]), u)
	out.hand = (from["hand"] as Vector2).lerp(to["hand"] as Vector2, u)

	out.dip += _jolt(keys, p, stage_seconds)


## Reposo: el arma en la mira y la mano donde la deje el apuntado. Conserva el
## punto de mano del instante anterior para que la mano no cruce el cuerpo al
## soltar, aunque con `grip` en 0 ese punto ya no pese.
static func _rest(from: Dictionary) -> Dictionary:
	return _key(1.0, &"", 0.0, 0.0, from["hand"] as Vector2, 0.0)


## La sacudida acumulada de los golpes ya pasados.
##
## Se suman todos los que estén dentro de la ventana en vez de tomar solo el
## último: con dos golpes muy pegados —la palmada y el cerrojo del rifle— tomar
## uno solo hace que el segundo apague al primero de golpe, y eso se ve como un
## salto en la pose.
static func _jolt(keys: Array, progress: float, stage_seconds: float) -> float:
	var window := JOLT_SECONDS / maxf(0.0001, stage_seconds)
	var total := 0.0

	for key in keys:
		var amount := float(key["jolt"])
		if amount <= 0.0:
			continue

		var elapsed := progress - float(key["at"])
		if elapsed < 0.0 or elapsed > window:
			continue

		# Golpe seco: arranca en su valor y se apaga. Al cuadrado, para que el
		# principio sea un chasquido y no una rampa.
		var fade := 1.0 - elapsed / window
		total += amount * fade * fade

	return total


## Los golpes que ocurren entre [param from] y [param to], en orden.
##
## Es lo que permite colgar un prop o un sonido en un instante exacto sin que el
## dibujo tenga que saber de props ni de sonido. El intervalo es abierto en
## `from` y cerrado en `to` para que ninguno salga dos veces; para que el golpe en
## 0.0 salga, hay que arrancar con `from` negativo.
static func beats_between(style: StringName, from: float, to: float) -> Array:
	var shape: Dictionary = styles().get(style, {})
	var keys: Array = shape.get("keys", [])
	var found: Array = []

	for key in keys:
		var beat: StringName = key["beat"]
		if beat == &"":
			continue

		var at := float(key["at"])
		if at > from and at <= to:
			found.append(beat)

	return found
