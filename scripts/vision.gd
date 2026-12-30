extends Node
## Qué ve el jugador local, y qué no.
##
## Dos cosas lo esconden a uno: que haya una pared en el medio y que esté lejos y a
## oscuras. La pared corta de golpe y a cualquier distancia; la oscuridad va
## borrando y solo de [constant NEAR_FADE] para allá. Ninguna de las dos se le
## aplica nunca al personaje propio.
##
## [b]Es de cliente y no toca la simulación.[/b] Cada máquina sigue recibiendo y
## simulando a todos los jugadores igual que antes: lo único que cambia es qué se
## dibuja. Ni un byte de red, ni un tick de rollback, ni una corrección distinta.
##
## Esa decisión se tomó a propósito y conviene tenerla escrita, porque la
## alternativa parece mejor de lejos. Un fog **autoritativo** —el servidor no te
## manda lo que no podés ver— es lo que hace imposible un wallhack, y por eso es lo
## que usa un juego competitivo. Cuesta tres cosas: hay que cortar la difusión de
## input (si no, cada cliente decide su propia censura y no censura nada), hay que
## mostrar a los rivales con retraso desde estado confirmado porque sin su input no
## se los puede extrapolar, y hay que compensar por lag la propia prueba de
## visibilidad o le ocultás a alguien a quien el tirador tiene en pantalla y su tiro
## no registra.
##
## Se eligió no pagar nada de eso porque hoy la trampa no es el problema y la
## fluidez sí. Y porque el ítem de visión de rayos X —ver [method reveal]— solo
## funciona bien de este lado: acá es dejar de ocultar y se ve en el mismo cuadro;
## con culling autoritativo el servidor tendría que empezar a mandarte gente al
## agarrarlo, así que el efecto llegaría una latencia tarde y con todos apareciendo
## de golpe. El ítem se sentiría roto justo en el instante que tiene que sentirse
## poderoso.
##
## El día que la trampa importe, esto se cambia por un `PeerVisibilityFilter` de
## netfox —que ya existe y ya lo consumen los dos sincronizadores— y esta clase se
## borra. Es reemplazable, no un cimiento.

const Parts := preload("res://scripts/body_parts.gd")
const GHOST := preload("res://scripts/ghost.gd")
const Level := preload("res://scripts/level.gd")

## A qué puntos del cuerpo del otro se tira un rayo.
##
## [b]Tres y no uno, y sobre el cuerpo y no al costado.[/b] Ver a alguien es ver
## **alguna parte** de alguien: la cabeza asomando sobre una plataforma es contacto
## visual aunque el torso esté tapado, y con un solo rayo al centro esa situación
## —que es la mitad de los duelos de un plataformero— daría invisible. Es la misma
## consulta que hace el sonido y por eso la comparten (ver [method Surface.blocks]),
## pero repartida distinto: el oído reparte a los costados de la línea porque el
## sonido rodea, la vista reparte sobre el blanco porque la vista no.
const BODY_POINTS: Array[Vector2] = [
	Parts.HEAD_OFFSET,
	Vector2.ZERO,
	Parts.FEET,
]

## Desde dónde se mira. La cabeza y no el centro del cuerpo: agachado detrás de una
## cornisa la diferencia son los 18 px que deciden si asomás o no.
const EYE: Vector2 = Parts.HEAD_OFFSET

## Hasta dónde llega la vista, en píxeles.
##
## [b]No es el borde de la pantalla, es más lejos.[/b] Recortar en el borde exacto
## se ve como que la gente se materializa al entrar en cuadro. Esto es un techo para
## cuando el mapa crezca —hoy la arena entera mide 2560 y esto no recorta a nadie—
## y está acá para que el día que haga falta sea un número y no un rediseño.
const SIGHT_RANGE: float = 1800.0

## Cuánta luz alcanza para ver a alguien entero, y por debajo de cuánta desaparece.
##
## [b]Las zonas oscuras no se dibujan a mano: son las que dejan las lámparas.[/b]
## Definir polígonos de sombra aparte habría sido más fácil de ajustar y habría
## mentido: el jugador decide dónde esconderse mirando la pantalla, así que el
## escondite tiene que ser exactamente lo que se ve oscuro. Se suma la luz que
## llega de cada lámpara del nivel —con su alcance, su energía y las sombras que
## le tapa la geometría— y eso es la zona oscura. Mover una lámpara cierra o abre
## un escondite, que es lo que convierte a la iluminación en diseño de nivel.
##
## Entre los dos números hay un desvanecido: alejarse de una lámpara borra al
## personaje de a poco. Ver [method Player.set_seen].
##
## [b]Los valores son de ajuste y están puestos contra el mapa actual.[/b] Con las
## lámparas de la arena, esto deja iluminada cada plataforma y la vertical de cada
## farol del piso, y deja dos corredores oscuros de unos 220 px en el suelo, entre
## farol y farol. Un mapa con otra iluminación va a querer otros números; están
## juntos y son dos para que sea un rato y no un rediseño.
const LIT: float = 0.25
const DARK: float = 0.05

## Hasta dónde se ve a alguien aunque esté a oscuras, y a partir de dónde manda
## la luz.
##
## [b]La oscuridad esconde a distancia, no al que tenés al lado.[/b] Un rival a dos
## cuerpos tuyo desapareciendo porque le falta un farol no se lee como sigilo, se
## lee como que el juego se rompió: lo tenés ahí, lo estás escuchando, y no está.
## Cerca se ve siempre; de [constant NEAR_FADE] para allá decide la luz y nada más,
## y entre los dos números se cruza de un régimen al otro sin escalón.
##
## Los valores están puestos contra lo que entra en pantalla: con la cámara actual
## se ven unos 800 px a cada lado, así que esto deja el escondite operando en el
## último tercio de la vista. Empezó en 220 y 600, y jugándolo los rivales aparecían
## demasiado encima: a 600 px ya hay que poder decidir, no recién enterarse.
const NEAR_FULL: float = 520.0
const NEAR_FADE: float = 820.0

## Debajo de esta atenuación, la luz de una lámpara ni se consulta.
##
## Es un corte por costo, no de diseño: cada lámpara que sí llega cuesta un rayo
## para saber si la geometría la tapa, y las que aportan una milésima no cambian
## ninguna decisión. Con quince lámparas en el mapa, esto deja dos o tres.
const LIGHT_CUTOFF: float = 0.02

## Nombre del nodo -> cuánto se lo veía el cuadro pasado. Sirve para disparar el
## fantasma exactamente en la transición y no en cada cuadro que sigue oculto.
var _was_seen: Dictionary = {}

## Las luces del nivel, leídas una vez por escenario. Son estáticas: si algún día parpadean o se
## rompen a tiros, esto pasa a releerse.
var _lights: Array[PointLight2D] = []

## Segundos que le quedan a la revelación. Ver [method reveal].
var _reveal_left: float = 0.0


## Muestra a todo el mundo durante [param seconds], atraviese lo que atraviese.
##
## Es el enganche del ítem de rayos X, y está acá en vez de adentro del ítem porque
## quien sabe qué se ve es esto. El ítem solo va a tener que llamar a esto.
##
## [b]Es local y no se pide permiso.[/b] Quien lo agarra lo ve en el mismo cuadro,
## sin viaje de red de por medio. Que el rival no se entere de que lo están viendo
## es parte del ítem.
func reveal(seconds: float) -> void:
	_reveal_left = maxf(_reveal_left, seconds)


## Si ahora mismo se está viendo todo.
func is_revealing() -> bool:
	return _reveal_left > 0.0


func _process(delta: float) -> void:
	_reveal_left = maxf(0.0, _reveal_left - delta)

	var players := _players()
	if players == null:
		return

	var local := _local_player(players)
	if local == null:
		# Sin personaje propio no hay desde dónde mirar: es el servidor dedicado, o
		# el instante entre entrar a la partida y aparecer. Se ve todo, que es lo
		# que había antes de que esto existiera.
		_show_all(players)
		return

	# Muerto se mira desde donde quedó la cámara, no desde el punto de aparición: si no,
	# el que te mató desaparecería de la pantalla.
	var eye := local.view_position() + EYE

	for node in players.get_children():
		var player := node as Player
		if player == null or player.is_local_player():
			continue

		if is_revealing():
			# Los rayos X pasan la pared y también la oscuridad: media revelación
			# no es un ítem, es una decepción.
			_apply(player, 1.0)
			continue

		if not _can_see(eye, player):
			# La pared tapa a cualquier distancia: no ver a través de algo no es un
			# problema de vista cansada, y acercarse no lo arregla.
			_apply(player, 0.0)
			continue

		# Se ve por lo que más lo muestre: la cercanía o la luz.
		var near := 1.0 - smoothstep(NEAR_FULL, NEAR_FADE, eye.distance_to(player.global_position))
		_apply(player, maxf(near, _exposure(player)))


## Si desde [param eye] se ve alguna parte de [param player].
func _can_see(eye: Vector2, player: Player) -> bool:
	var body := player.global_position
	if eye.distance_squared_to(body) > SIGHT_RANGE * SIGHT_RANGE:
		return false

	for point in BODY_POINTS:
		if not Surface.blocks(self, eye, body + point, Surface.SIGHT_LAYER):
			return true

	return false


## Cuánta luz le está dando a [param player], de 0 a 1.
##
## Suma lo que le llega de cada lámpara del nivel y lo pasa por los dos umbrales.
## Una lámpara que tiene geometría en el medio no cuenta: es lo que hace que la
## banda de sombra debajo de una plataforma sea un escondite de verdad y no solo
## una zona más oscura del dibujo.
func _exposure(player: Player) -> float:
	var at := player.global_position
	var total := 0.0

	for light in _level_lights():
		if not light.is_visible_in_tree() or light.energy <= 0.0:
			continue

		var radius := _radius(light)
		if radius <= 0.0:
			continue

		var t := light.global_position.distance_to(at) / radius
		if t >= 1.0:
			continue

		# El degradado de la lámpara cae rápido cerca del borde; un cuadrado se le
		# parece bastante y evita muestrear la textura por jugador y por cuadro.
		var falloff := (1.0 - t) * (1.0 - t)
		if light.energy * falloff < LIGHT_CUTOFF:
			continue

		if Surface.blocks(self, light.global_position, at):
			continue

		total += light.energy * falloff
		if total >= LIT:
			break

	return smoothstep(DARK, LIT, total)


## Hasta dónde llega una lámpara, en píxeles.
func _radius(light: PointLight2D) -> float:
	if light.texture == null:
		return 0.0

	return 0.5 * float(light.texture.get_width()) * light.texture_scale


## Aplica cuánto se ve un rival, y deja el fantasma si se acaba de perder de vista.
##
## [b]El fantasma solo sale cuando alguien desaparece de golpe estando bien
## visible.[/b] Esa sola regla separa los dos casos sin tener que preguntarle a
## nadie cuál fue la causa: meterse detrás de una pared corta de 1 a 0 en un cuadro
## y deja la marca, mientras que alejarse de una lámpara pasa por todos los valores
## intermedios y se apaga sin dejar nada. Que sean distintos es correcto: de la
## pared sabés dónde entró, de la oscuridad no.
func _apply(player: Player, amount: float) -> void:
	var key := player.name
	var before: float = _was_seen.get(key, 1.0)
	_was_seen[key] = amount

	if before >= 0.5 and amount <= 0.0 and not player.dead:
		_leave_ghost(player)

	player.set_seen(amount)


## Cambió el escenario: las luces recordadas ya no existen.
func forget_level() -> void:
	_lights.clear()
	_was_seen.clear()


## Las luces del nivel, cacheadas. Ver [method Level.lights].
func _level_lights() -> Array[PointLight2D]:
	if not _lights.is_empty():
		return _lights

	var scene := get_tree().current_scene
	var level: Level = scene.get("level") if scene != null else null
	if level != null:
		_lights = level.lights()

	return _lights


func _leave_ghost(player: Player) -> void:
	var parent := _effects_parent()
	if parent == null:
		return

	var ghost := GHOST.new()
	ghost.color = Player.color_for_peer(player.name.to_int())
	parent.add_child(ghost)
	ghost.global_position = player.global_position


func _show_all(players: Node) -> void:
	for node in players.get_children():
		var player := node as Player
		if player != null:
			player.set_seen(1.0)

	_was_seen.clear()


## El personaje de esta máquina, o null si todavía no hay ninguno.
func _local_player(players: Node) -> Player:
	for node in players.get_children():
		var player := node as Player
		if player != null and player.is_local_player():
			return player

	return null


func _players() -> Node:
	var scene := get_tree().current_scene
	return scene.get_node_or_null("Players") if scene != null else null


## El mismo contenedor donde viven las balas y las explosiones: el fantasma se
## queda en el mundo y no puede colgar del personaje, que justamente se fue.
func _effects_parent() -> Node:
	var scene := get_tree().current_scene
	return scene.get_node_or_null("Projectiles") if scene != null else null
