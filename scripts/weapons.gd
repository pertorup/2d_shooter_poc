extends Node
## Catálogo de armas.
##
## Cada arma es un objeto con estadísticas propias: cambiarla cambia el juego,
## no solo el dibujo. El personaje queda igual y solo se reemplaza lo que
## cuelga de su mano.
##
## Por red viaja el **índice** en este catálogo, no el arma entera. Eso obliga a
## que el orden de esta lista sea idéntico en todas las máquinas, lo cual está
## garantizado porque el chequeo de versión rechaza clientes distintos.
##
## [b]Por qué un catálogo de datos y no una escena por arma.[/b] La forma
## habitual en Godot sería un PackedScene por arma con su propio script. Acá no
## conviene, y no por gusto: el índice de esta lista ya es lo que viaja por red y
## lo que el servidor valida, y el archivo de configuración ya permite cambiar
## daño, cadencia, cargador o retroceso **sin recompilar ni redesplegar**. En una
## etapa de ajustar números hasta que el juego se sienta bien, eso vale más que
## el polimorfismo: una escena por arma obligaría a exportar y reenviar el
## cliente por cada cambio de balance. Lo que sí es específico de cada arma —un
## perdigón, una explosión— entra por campos de datos (`pellets`,
## `explosion_radius`), no por herencia.
##
## `sprite_size` y `sprite_color` son andamiaje hasta tener el spritesheet.
## Cuando llegue, se cambian por `texture` y `region` y no hay que tocar nada
## más: el arma ya es un objeto reemplazable.

const Config := preload("res://scripts/game_config.gd")
const WeaponState := preload("res://scripts/weapon_state.gd")

## Estadísticas de un arma, con su valor de fábrica.
##
## [b]Esta tabla es la definición del formato.[/b] De acá salen la lectura del
## archivo, la serialización para mandarlo por red y el relleno de un arma que no
## declare el campo. Agregar una estadística nueva es agregar una línea acá: ni
## `_normalize` ni `to_data` ni el archivo de configuración se tocan.
##
## El tipo del valor de fábrica es el que se le impone a lo que venga del
## archivo. Un `"pellets": 8.5` entra como 8 y un `"automatic": 1` entra como
## true. Es más que prolijidad: la simulación compara enteros de tick, y un float
## colado desde un archivo editado a mano desincroniza en silencio.
const FIELDS: Dictionary = {
	# --- Daño y balística -------------------------------------------------
	"damage": 20,
	"bullet_speed": 900.0,
	"bullet_range": 900.0,
	## Distancia del centro del jugador a la que nace el proyectil, para que no
	## salga adentro de su propio cuerpo.
	"muzzle_offset": 34.0,

	# --- Cadencia, cargador y recarga -------------------------------------
	## Ticks de red entre dos disparos. A 60 Hz: RPM = 3600 / cooldown_ticks.
	"cooldown_ticks": 12,
	"magazine_size": 12,
	## Recarga completa: cuánto tarda toda la operación, **en seco**.
	## Recarga bala por bala: cuánto tarda **cada** bala.
	"reload_ticks": 48,
	## Lo que tarda la misma recarga hecha con bala en recámara. En 0 no hay
	## distinción y tarda lo mismo que en seco.
	##
	## [b]Es la decisión táctica del género: recargar temprano sale más barato.[/b]
	## En seco hay que montar el arma, y eso cuesta tiempo — la animación ya lo
	## muestra (ver reload_choreography.gd) y este número es lo que lo hace pesar.
	## `reload_ticks` sigue siendo el caso en seco, así que agregar esto no empeora
	## ninguna arma respecto de como estaba: solo premia llegar cargado.
	##
	## Las armas que cargan de a una bala lo ignoran: cada cartucho tarda lo que
	## tarda y no hay un cerrojo que montar una vez al final.
	"reload_ticks_tactical": 0,
	"reload_per_shell": false,

	# --- Coreografía de la recarga (ver reload_choreography.gd) -----------
	## Qué gestos tiene la recarga y en qué orden: "pistol", "smg", "rifle",
	## "shell" (de a un cartucho, con bombeo en el último) o "tube".
	##
	## Es lo único del arma que elige una forma en vez de un número, y es a
	## propósito: los tiempos y el peso se ajustan desde acá, pero la secuencia de
	## gestos es animación y vive en código, donde se puede probar en headless. Un
	## estilo que no exista deja al arma sin animación de recarga y no rompe nada.
	"reload_style": "pistol",
	## Cuánto baja el caño en el punto más hondo de la recarga, en grados. Es lo
	## que hace que un arma se sienta liviana o pesada: la pistola apenas se
	## descuelga de la mira y el lanzacohetes se baja entero.
	"reload_dip_degrees": 26.0,
	## Cuánto se acerca el arma al cuerpo en ese mismo punto, en píxeles.
	"reload_pull": 4.0,
	## Si la recarga suelta un cargador al piso (ver magazine_drop.gd). Es visual y
	## no toca la simulación; está acá por lo mismo que `casing`: una escopeta que
	## carga de a un cartucho y un lanzacohetes no tiran cargador.
	"reload_drop_mag": true,
	## Si sostener el gatillo sigue disparando. Se resuelve en la máquina del
	## tirador (ver Player._on_network_tick): no es una validación de servidor
	## porque no da ventaja — sostener el gatillo de un arma semiautomática le
	## daría la misma cadencia que ya tiene apretando rápido.
	"automatic": false,

	# --- Dispersión --------------------------------------------------------
	## Proyectiles por disparo. Más de uno es una escopeta: un tiro, un cargador
	## descontado, varios perdigones.
	"pellets": 1,
	## Imprecisión propia del arma, en grados, no acumulativa. Con varios
	## perdigones es lo que los abre en abanico. Es el piso del cono: el bloom se
	## le suma encima.
	"spread_degrees": 0.6,
	## Precisión absoluta: el proyectil sale exactamente por donde apunta la mira,
	## sin cono y sin desvío por retroceso. El caño igual patea en pantalla.
	"pinpoint": false,

	# --- Bloom (ver weapon_bloom.gd) --------------------------------------
	## Grados que abre el cono cada disparo, pasadas las balas libres.
	"bloom_per_shot": 0.5,
	## Techo de lo que puede abrir disparando.
	"bloom_max": 4.0,
	## Con qué rapidez se cierra, en grados por segundo y de forma exponencial: se
	## asienta rápido al principio y cada vez más lento. 6.0 deja el cono al 5% en
	## medio segundo.
	"bloom_recovery": 6.0,
	## Cuántos disparos de la ráfaga no abren el cono. Es la ventana de precisión
	## de un arma automática: en tiros sueltos y ráfagas cortas no se paga bloom.
	"bloom_free_shots": 0,
	## Grados que suma disparar a la corrida, a velocidad máxima. Es inmediato y no
	## se acumula: frenar lo saca en el mismo tick.
	"bloom_move": 1.2,
	## Ticks sin disparar tras los que se corta la ráfaga y se recuperan las balas
	## libres. Corto a propósito: sostener el gatillo nunca llega a cumplirlo,
	## soltarlo un instante sí.
	"burst_reset_ticks": 24,

	# --- Retroceso (ver weapon_recoil.gd) ---------------------------------
	## Grados que sube el caño por disparo.
	"recoil_kick": 1.2,
	## Techo de lo acumulado sosteniendo el gatillo.
	"recoil_max": 4.0,
	## Grados que recupera por tick. 0.3 son 18 grados por segundo.
	"recoil_recovery": 0.25,
	## Cuánto del retroceso se va para los costados, como fracción del vertical.
	"recoil_horizontal": 0.3,

	# --- Explosión al impactar --------------------------------------------
	## Radio 0 es un arma sin explosión, que son casi todas.
	"explosion_radius": 0.0,
	"explosion_damage": 0,

	# --- Efectos ----------------------------------------------------------
	## Si el disparo tira un casquillo (ver shell_casing.gd). Es puramente visual y
	## no toca la simulación; está acá y no en el rig porque es una propiedad del
	## arma, y un lanzacohetes no escupe latón.
	"casing": true,

	# --- Inventario (ver loot_world.gd) -----------------------------------
	## Con qué tecla se equipa. En 0 es su lugar en la lista. Varias armas pueden
	## compartir tecla: apretarla de nuevo pasa a la siguiente que se tenga.
	"slot": 0,
	## Reserva que no se acaba. Es lo que hace que la pistola no se pierda nunca.
	"infinite_ammo": false,
	## Balas de reserva que da un cofre, o un arma del piso, y cuántas se pueden
	## llevar. El cargador va aparte: un arma nueva viene además con él lleno.
	"ammo_pickup": 0,
	"ammo_max": 0,
	## Qué tan seguido sale de un cofre, comparada con las demás. En 0 no sale.
	"chest_weight": 1.0,

	# --- Cuerpo a cuerpo --------------------------------------------------
	## Golpea en un arco delante del personaje en vez de tirar un proyectil.
	"melee": false,
	## Hasta dónde llega, medido desde el hombro, y qué tan ancho es el golpe.
	"melee_range": 0.0,
	"melee_arc_degrees": 90.0,
	## Cuánto dura el dibujo del golpe. En 0 el arma no se revolea: vibra.
	"swing_ticks": 12,
}

## Catálogo en uso. Arranca con los valores de fábrica y lo pisa el archivo de
## configuración al arrancar; en una partida, lo pisa lo que manda el servidor.
var catalog: Array[Dictionary] = []

## Los valores de fábrica ya normalizados. Sirve para saber si esta máquina tocó
## las armas, y así un cliente que no cambió nada no se las pisa al resto.
var _factory: Array[Dictionary] = []

## Armas de fábrica. Cada una declara solo lo suyo: todo lo que no diga sale de
## [constant FIELDS].
##
## [b]El orden es el de las teclas 1..6.[/b] Cambiarlo cambia lo que significa el
## índice que viaja por red, así que un build con otro orden es incompatible con
## este — lo cual está cubierto por el chequeo de versión, que no deja entrar a
## un cliente distinto.
##
## La tecla 6 es la del cuerpo a cuerpo y la comparten varias, por el campo `slot`.
## Agregar otra es agregar una entrada más acá y en `game_config.json`: no hay nada
## más que registrar en ningún lado.
const DEFAULTS: Array[Dictionary] = [
	{
		# 1 — Precisión. Cadencia media, retroceso bajo, recarga rápida. Es la
		# vara contra la que se miden las demás.
		"id": "pistola",
		"name": "Pistola",
		"damage": 20,
		"cooldown_ticks": 12,   # 300 RPM
		"magazine_size": 12,
		# La única que nunca se queda sin reserva, que no sale de un cofre y que no
		# se cae al morir.
		"infinite_ammo": true,
		"chest_weight": 0.0,
		"reload_ticks": 48,     # 0,80 s en seco
		"reload_ticks_tactical": 36,  # 0,60 s con bala en recámara
		"reload_style": "pistol",
		"reload_dip_degrees": 22.0,
		"reload_pull": 3.0,
		"bullet_speed": 900.0,
		"bullet_range": 900.0,
		"muzzle_offset": 34.0,
		"spread_degrees": 0.5,
		# Spamear clicks abre el cono, pero moderado: sigue siendo el arma de
		# precisión. Una pausa de 0,4 s corta la ráfaga.
		"bloom_per_shot": 1.0,
		"bloom_max": 2.5,
		"bloom_recovery": 3.0,
		"bloom_free_shots": 0,
		"bloom_move": 1.1,
		"burst_reset_ticks": 24,
		"recoil_kick": 1.2,
		"recoil_max": 5.0,
		"recoil_recovery": 0.07,
		"recoil_horizontal": 0.30,
		"sprite_size": Vector2(16, 5),
		"sprite_color": Color(0.85, 0.85, 0.9),
	},
	{
		# 2 — Corto alcance. Poco daño por bala y cadencia altísima: el
		# retroceso creciente es lo que le pone el techo, no el cargador.
		"id": "smg",
		"name": "SMG",
		"damage": 9,
		"cooldown_ticks": 4,    # 900 RPM
		"magazine_size": 30,
		"ammo_pickup": 60,
		"ammo_max": 180,
		"reload_ticks": 72,     # 1,20 s en seco
		"reload_ticks_tactical": 54,  # 0,90 s con bala en recámara
		"reload_style": "smg",
		"reload_dip_degrees": 28.0,
		"reload_pull": 4.5,
		"automatic": true,
		"bullet_speed": 1250.0,
		"bullet_range": 700.0,
		"muzzle_offset": 38.0,
		"spread_degrees": 1.6,
		# Las tres primeras salen limpias y de la cuarta en adelante el cono se va
		# de mano: es lo que hace que las ráfagas cortas sean la forma de usarla y
		# sostener el gatillo, la forma de perder. `burst_reset_ticks` es 12 contra
		# una cadencia de 4, o sea que hay que soltar de verdad para recuperarlas.
		"bloom_per_shot": 1.2,
		"bloom_max": 6.0,
		"bloom_recovery": 5.0,
		"bloom_free_shots": 3,
		"bloom_move": 2.4,
		"burst_reset_ticks": 12,
		"recoil_kick": 1.1,
		"recoil_max": 14.0,
		"recoil_recovery": 0.14,
		"recoil_horizontal": 0.55,
		"sprite_size": Vector2(22, 5),
		"sprite_color": Color(0.56, 0.60, 0.66),
	},
	{
		# 3 — Ráfaga a quemarropa. Ocho perdigones de 11: 88 si entran todos, y
		# a 420 px de alcance eso solo pasa encima del rival.
		"id": "escopeta",
		"name": "Escopeta",
		"damage": 11,
		"cooldown_ticks": 51,   # 70 RPM
		"magazine_size": 6,
		"ammo_pickup": 12,
		"ammo_max": 36,
		# Bala por bala: 20 ticks cada una, o sea 2,0 s el cargador entero.
		"reload_ticks": 20,
		"reload_per_shell": true,
		# De a un cartucho: el arma se queda abajo entre uno y otro y solo sube al
		# final, bombeando. El hundimiento es el más chico del catálogo porque este
		# gesto se repite seis veces seguidas.
		"reload_style": "shell",
		"reload_dip_degrees": 16.0,
		"reload_pull": 3.0,
		"reload_drop_mag": false,
		"pellets": 8,
		"bullet_speed": 750.0,
		"bullet_range": 420.0,
		"muzzle_offset": 40.0,
		# El cono de perdigones ya es enorme: el bloom acá es un agregado chico y
		# lento, para que dos tiros seguidos abran un poco más sin volverla
		# inservible.
		"spread_degrees": 7.0,
		"bloom_per_shot": 4.0,
		"bloom_max": 4.0,
		"bloom_recovery": 2.0,
		"bloom_free_shots": 0,
		"bloom_move": 1.6,
		"burst_reset_ticks": 60,
		"recoil_kick": 4.0,
		"recoil_max": 11.0,
		"recoil_recovery": 0.06,
		"recoil_horizontal": 0.40,
		"sprite_size": Vector2(26, 7),
		"sprite_color": Color(0.78, 0.55, 0.38),
	},
	{
		# 4 — Versátil. Automática pero controlada: la cadencia es la mitad de la
		# SMG y el retroceso se recupera antes de que el patrón se vaya de mano.
		"id": "rifle",
		"name": "Rifle",
		"damage": 16,
		"cooldown_ticks": 7,    # ~514 RPM
		"magazine_size": 20,
		"ammo_pickup": 40,
		"ammo_max": 120,
		"reload_ticks": 84,     # 1,40 s en seco
		"reload_ticks_tactical": 62,  # 1,03 s con bala en recámara
		"reload_style": "rifle",
		"reload_dip_degrees": 30.0,
		"reload_pull": 5.0,
		"automatic": true,
		"bullet_speed": 1500.0,
		"bullet_range": 1400.0,
		"muzzle_offset": 42.0,
		"spread_degrees": 0.9,
		# Dos balas libres y una apertura menor que la SMG: aguanta ráfagas de
		# cuatro o cinco antes de empezar a rociar.
		"bloom_per_shot": 1.5,
		"bloom_max": 4.5,
		"bloom_recovery": 5.0,
		"bloom_free_shots": 2,
		"bloom_move": 1.7,
		"burst_reset_ticks": 15,
		"recoil_kick": 1.6,
		"recoil_max": 9.0,
		"recoil_recovery": 0.17,
		"recoil_horizontal": 0.35,
		"sprite_size": Vector2(28, 4),
		"sprite_color": Color(0.6, 0.72, 0.55),
	},
	{
		# 5 — Explosión. Proyectil lento —el más lento del catálogo— y un solo tiro
		# antes de recargar: el costo de errar es la recarga entera.
		"id": "rocket",
		"name": "Rocket Launcher",
		"damage": 45,           # impacto directo, aparte de la explosión
		"cooldown_ticks": 90,   # 40 RPM
		"magazine_size": 1,
		"ammo_pickup": 2,
		"ammo_max": 6,
		"chest_weight": 0.5,
		"reload_ticks": 150,    # 2,50 s
		# La recarga más grande del catálogo: el arma baja del hombro entera y el
		# cohete entra por atrás. No tira cargador — no hay cargador que tirar.
		"reload_style": "tube",
		"reload_dip_degrees": 38.0,
		"reload_pull": 8.0,
		"reload_drop_mag": false,
		# [b]Lento, pero no tanto como para que se le pueda ganar corriendo.[/b] Estaba
		# en 420, que es **exactamente** `player.speed`: un jugador que huía en línea
		# recta viajaba a la par del cohete y nunca lo alcanzaba, así que a media
		# distancia el arma no podía pegarle a nadie que estuviera corriendo. Sigue
		# siendo el proyectil más lento del catálogo —la mitad que la pistola— y por lo
		# tanto sigue siendo esquivable de costado, que es lo que se quería; lo que ya
		# no se puede es escaparle de frente.
		"bullet_speed": 850.0,
		"bullet_range": 1200.0,
		"muzzle_offset": 46.0,
		# Precisión absoluta: el cohete sale clavado a la mira, corriendo, saltando
		# o con el caño en el cielo. Errar es culpa del jugador y de nadie más — es
		# lo único que justifica que un solo tiro haga 45 + 70.
		"spread_degrees": 0.0,
		"pinpoint": true,
		"bloom_per_shot": 0.0,
		"bloom_max": 0.0,
		"bloom_recovery": 0.0,
		"bloom_free_shots": 0,
		"bloom_move": 0.0,
		"burst_reset_ticks": 60,
		"recoil_kick": 6.0,
		"recoil_max": 12.0,
		"recoil_recovery": 0.4,
		"recoil_horizontal": 0.30,
		"explosion_radius": 110.0,
		"explosion_damage": 70,
		# Un lanzacohetes no escupe latón.
		"casing": false,
		"sprite_size": Vector2(34, 9),
		"sprite_color": Color(0.69, 0.42, 0.29),
	},
	{
		# 6 — Cuerpo a cuerpo. Las cuatro comparten la tecla: se junta la que toque y
		# apretando 6 de nuevo se pasa a la siguiente. Ninguna gasta munición; lo que
		# pagan es tener que llegar.
		#
		# Hacha: el golpe más fuerte y el más lento. Errarlo cuesta caro.
		"id": "hacha",
		"name": "Hacha",
		"slot": 6,
		"melee": true,
		"pinpoint": true,
		"bloom_per_shot": 0.0,
		"bloom_max": 0.0,
		"bloom_move": 0.0,
		"damage": 150,
		"cooldown_ticks": 48,
		"melee_range": 62.0,
		"melee_arc_degrees": 110.0,
		"swing_ticks": 20,
		"magazine_size": 0,
		"chest_weight": 0.6,
		"casing": false,
		"reload_drop_mag": false,
		"recoil_kick": 0.0,
		"sprite_size": Vector2(32, 6),
		"sprite_color": Color(0.70, 0.72, 0.76),
	},
	{
		# Motosierra: poco por golpe y diez golpes por segundo. No perdona al que se
		# deja alcanzar, y se escucha venir.
		"id": "motosierra",
		"name": "Motosierra",
		"slot": 6,
		"melee": true,
		"pinpoint": true,
		"bloom_per_shot": 0.0,
		"bloom_max": 0.0,
		"bloom_move": 0.0,
		"automatic": true,
		"damage": 34,
		"cooldown_ticks": 6,
		"melee_range": 56.0,
		"melee_arc_degrees": 60.0,
		"swing_ticks": 0,
		"magazine_size": 0,
		"chest_weight": 0.4,
		"casing": false,
		"reload_drop_mag": false,
		"recoil_kick": 0.8,
		"recoil_max": 3.0,
		"recoil_recovery": 0.3,
		"sprite_size": Vector2(36, 8),
		"sprite_color": Color(0.90, 0.45, 0.15),
	},
	{
		# Cuchilla: corta y rápida. Tres golpes.
		"id": "cuchilla",
		"name": "Cuchilla de carnicero",
		"slot": 6,
		"melee": true,
		"pinpoint": true,
		"bloom_per_shot": 0.0,
		"bloom_max": 0.0,
		"bloom_move": 0.0,
		"damage": 60,
		"cooldown_ticks": 20,
		"melee_range": 48.0,
		"melee_arc_degrees": 100.0,
		"swing_ticks": 11,
		"magazine_size": 0,
		"chest_weight": 0.6,
		"casing": false,
		"reload_drop_mag": false,
		"recoil_kick": 0.0,
		"sprite_size": Vector2(20, 7),
		"sprite_color": Color(0.80, 0.82, 0.86),
	},
	{
		# Katana: la de más alcance y el arco más ancho. Dos golpes.
		"id": "katana",
		"name": "Katana",
		"slot": 6,
		"melee": true,
		"pinpoint": true,
		"bloom_per_shot": 0.0,
		"bloom_max": 0.0,
		"bloom_move": 0.0,
		"damage": 80,
		"cooldown_ticks": 30,
		"melee_range": 74.0,
		"melee_arc_degrees": 130.0,
		"swing_ticks": 13,
		"magazine_size": 0,
		"chest_weight": 0.4,
		"casing": false,
		"reload_drop_mag": false,
		"recoil_kick": 0.0,
		"sprite_size": Vector2(42, 3),
		"sprite_color": Color(0.88, 0.90, 0.95),
	},
]


## Techo de vida de un proyectil quieto, en ticks. Solo se usa cuando la
## velocidad es 0 y la cuenta normal no se puede hacer.
const STUCK_LIFETIME_TICKS: int = 120

## Ticks de gracia por encima de lo que el proyectil necesita para agotar su
## alcance. Cubre el redondeo y los ticks que el servidor le adelanta a mano al
## compensar latencia.
const LIFETIME_MARGIN_TICKS: int = 30


## Cuántos ticks puede vivir un proyectil antes de que se lo dé por colgado.
##
## [b]Es una red de seguridad, no su vida útil.[/b] Lo que tiene que matar a un
## proyectil sano es agotar el alcance —eso explota y hace daño—; esto existe
## solo para que uno que se quedó quieto no viva para siempre, porque la
## distancia recorrida deja de crecer y el corte por alcance nunca llega.
##
## Por eso se deriva de la velocidad y el alcance del arma en vez de ser una
## constante. Con 120 ticks fijos, el lanzacohetes —el proyectil más lento del
## catálogo, y en su día 7 px por tick— moría de viejo a los 840 px de los 1200 que
## le tocaban: desaparecía en el aire sin explotar y sin hacerle daño a nadie. Las
## demás armas van al doble o al triple de velocidad y nunca se acercaron al
## techo, así que el problema era invisible salvo con el cohete.
static func lifetime_ticks(speed: float, max_range: float, ticktime: float) -> int:
	var per_tick := speed * ticktime
	if per_tick <= 0.0:
		return STUCK_LIFETIME_TICKS

	return ceili(max_range / per_tick) + LIFETIME_MARGIN_TICKS


func _init() -> void:
	# Antes que cualquier _ready: player.gd consulta el arma equipada apenas se
	# crea, y un catálogo vacío ahí es un índice fuera de rango.
	_factory = _normalize_all(DEFAULTS)
	catalog = _factory.duplicate(true)


func _ready() -> void:
	load_from_file()


func get_def(index: int) -> Dictionary:
	return catalog[clampi(index, 0, catalog.size() - 1)]


func count() -> int:
	return catalog.size()


## Tamaño del cargador de cada arma, en orden. Lo usa WeaponState para arrancar
## con todos los cargadores llenos sin tener que conocer el catálogo.
func magazine_sizes() -> PackedInt32Array:
	var sizes := PackedInt32Array()
	sizes.resize(catalog.size())
	for i in catalog.size():
		sizes[i] = int(catalog[i]["magazine_size"])

	return sizes


## Reserva con la que arranca cada arma: sin fondo la que es infinita, nada el resto.
func starting_reserves() -> PackedInt32Array:
	var reserves := PackedInt32Array()
	reserves.resize(catalog.size())
	for i in catalog.size():
		reserves[i] = WeaponState.INFINITE if catalog[i]["infinite_ammo"] else 0

	return reserves


## Con qué tecla se equipa un arma, de 1 en adelante.
func slot_of(index: int) -> int:
	var slot := int(get_def(index)["slot"])
	return slot if slot > 0 else index + 1


## Las armas con las que arranca todo el mundo, como máscara de bits por índice.
func starting_mask() -> int:
	var mask := 0
	for i in catalog.size():
		if catalog[i]["infinite_ammo"]:
			mask |= 1 << i

	# Un catálogo sin ninguna infinita dejaría a la gente con las manos vacías.
	return mask if mask != 0 else 1


## A qué arma lleva apretar la tecla [param slot] teniendo [param owned] y con
## [param current] en la mano, o -1 si no hay ninguna.
func pick_for_slot(slot: int, owned: int, current: int) -> int:
	# Se arranca a buscar después de la actual: si la tecla es la suya, eso es pasar a
	# la siguiente de las que la comparten.
	for step in range(1, catalog.size() + 1):
		var index := posmod(current + step, catalog.size())
		if slot_of(index) == slot and owned & (1 << index) != 0:
			return index

	return -1


## La siguiente de las que se tienen ([param step] 1) o la anterior (-1), dando la vuelta.
func cycle(owned: int, current: int, step: int) -> int:
	for i in range(1, catalog.size() + 1):
		var index := posmod(current + step * i, catalog.size())
		if owned & (1 << index) != 0:
			return index

	return current


## Sortea qué sale de un cofre para quien ya tiene [param owned], o -1 si nada.
##
## Un arma de mano repetida no serviría de nada —no lleva munición—, así que esas solo
## salen si no se la tiene.
func roll_chest(owned: int, roll: float) -> int:
	var weights := PackedFloat32Array()
	var total := 0.0
	for i in catalog.size():
		var weight := maxf(0.0, float(catalog[i]["chest_weight"]))
		if catalog[i]["melee"] and owned & (1 << i) != 0:
			weight = 0.0
		weights.append(weight)
		total += weight

	var left := clampf(roll, 0.0, 0.999999) * total
	for i in catalog.size():
		if weights[i] <= 0.0:
			continue
		if left < weights[i]:
			return i
		left -= weights[i]

	return -1


## Relee el archivo. Devuelve cuántas armas quedaron cargadas.
func load_from_file(reload: bool = false) -> int:
	var entries := Config.list_section("weapons", reload)
	if entries.is_empty():
		return catalog.size()

	apply_data(entries)
	return catalog.size()


## Reemplaza el catálogo entero. Lo usa tanto la lectura del archivo como la
## puesta al día que manda el servidor.
##
## Se reemplaza todo y no se hace merge a propósito: si el cliente tuviera un
## arma de más, los índices dejarían de significar lo mismo en las dos puntas y
## un disparo se resolvería con estadísticas distintas en cada máquina.
func apply_data(entries: Array) -> void:
	var loaded := _normalize_all(entries)

	if loaded.is_empty():
		push_warning("El catálogo de armas quedó vacío, se mantiene el anterior")
		return

	catalog = loaded


## Entradas sin `id` son bloques de comentario, que es como el resto del archivo
## de configuración documenta cada sección (`_leeme`, `_nota`). JSON no tiene
## comentarios, así que la convención es esa; acá hay que respetarla o el bloque
## de ayuda entraría como un arma más y **correría todos los índices**, que es lo
## único que viaja por red.
func _normalize_all(entries: Array) -> Array[Dictionary]:
	var loaded: Array[Dictionary] = []
	for entry in entries:
		if typeof(entry) != TYPE_DICTIONARY or not entry.has("id"):
			continue

		loaded.append(_normalize(entry))

	return loaded


## Completa una entrada del archivo con los valores de fábrica y le impone el
## tipo de cada campo. Los tipos que JSON no sabe expresar se arman acá: el
## tamaño viene como [w, h] y el color como "#rrggbb".
func _normalize(entry: Dictionary) -> Dictionary:
	var def := {
		"id": str(entry.get("id", "arma")),
		"name": str(entry.get("name", entry.get("id", "Arma"))),
		"sprite_size": Vector2(16, 5),
		"sprite_color": Color(0.85, 0.85, 0.9),
	}

	for field in FIELDS:
		def[field] = _coerce(entry.get(field, FIELDS[field]), FIELDS[field])

	var size: Variant = entry.get("sprite_size")
	if typeof(size) == TYPE_ARRAY and size.size() >= 2:
		def["sprite_size"] = Vector2(float(size[0]), float(size[1]))
	elif typeof(size) == TYPE_VECTOR2:
		def["sprite_size"] = size

	var color: Variant = entry.get("sprite_color")
	if typeof(color) == TYPE_STRING and Color.html_is_valid(color):
		def["sprite_color"] = Color.html(color)
	elif typeof(color) == TYPE_COLOR:
		def["sprite_color"] = color

	return def


## Lleva [param value] al tipo de [param prototype]. Un campo con basura adentro
## cae en el valor de fábrica en vez de tumbar la partida: el archivo lo edita
## una persona a mano y se equivoca.
static func _coerce(value: Variant, prototype: Variant) -> Variant:
	match typeof(prototype):
		TYPE_BOOL:
			if typeof(value) == TYPE_BOOL:
				return value
			if typeof(value) in [TYPE_INT, TYPE_FLOAT]:
				return float(value) > 0.5
			return prototype
		TYPE_INT:
			return int(value) if typeof(value) in [TYPE_INT, TYPE_FLOAT] else prototype
		TYPE_FLOAT:
			return float(value) if typeof(value) in [TYPE_INT, TYPE_FLOAT] else prototype
		TYPE_STRING:
			# Un número donde se esperaba un nombre no se convierte: "26" no es un
			# estilo de recarga, es un campo mal escrito, y caer en el de fábrica es
			# lo que hace que el arma siga siendo jugable.
			if typeof(value) in [TYPE_STRING, TYPE_STRING_NAME]:
				return str(value)
			return prototype

	return value


## Si el catálogo en uso se apartó del de fábrica. Sirve para que un cliente que
## no tocó las armas no se las pise al resto al entrar.
func differs_from_defaults() -> bool:
	if catalog.size() != _factory.size():
		return true

	for i in catalog.size():
		for key in catalog[i]:
			if not _factory[i].has(key):
				return true

			# El color se escribe en el archivo con 8 bits por canal: comparado como
			# número, el mismo color da siempre distinto.
			var ours: Variant = catalog[i][key]
			var theirs: Variant = _factory[i][key]
			if ours is Color:
				var gap: Color = ours - theirs
				if maxf(absf(gap.r), maxf(absf(gap.g), absf(gap.b))) > 0.01:
					return true
			elif ours != theirs:
				return true

	return false


## Para mandarlo por red: se serializa a la misma forma del archivo para que sea
## un solo formato en todo el sistema.
func to_data() -> Array:
	var out: Array = []
	for def in catalog:
		var entry := {
			"id": def["id"],
			"name": def["name"],
			"sprite_size": [def["sprite_size"].x, def["sprite_size"].y],
			"sprite_color": "#" + def["sprite_color"].to_html(false),
		}
		for field in FIELDS:
			entry[field] = def[field]

		out.append(entry)

	return out
