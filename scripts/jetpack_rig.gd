extends Node2D
## La mochila que el personaje lleva puesta, con su fuego.
##
## Cuelga del slot "back" del rig, que ya está ubicado y con el z_index puesto
## para quedar detrás del torso. Se instancia al levantar el jetpack y se saca al
## perderlo: el personaje no se entera de nada más que eso.
##
## Es presentación pura. El combustible, el empuje y quién puede volar los
## resuelve la simulación en player.gd; acá solo se prende y se apaga el fuego.

const Kit := preload("res://scripts/arte/kit.gd")

const CHORRO := "res://resources/arte/efectos/chorro.gdshader"

## Queda en memoria: si se suelta entre un uso y otro, Godot la vuelve a compilar y se
## nota como un tirón. Se carga recién al dibujar, para que el servidor no la toque.
static var _shader: Shader = null
const Flash := preload("res://scripts/muzzle_flash.gd")

## Boca de cada tobera y medida del cuadro donde arde el chorro.
const NOZZLES: Array[Vector2] = [Vector2(-4, 10), Vector2(4, 10)]
const JET_SIZE: Vector2 = Vector2(28, 44)
const JET_LIGHT: float = 0.85

const BODY: Color = Color(0.66, 0.68, 0.74)
const TRIM: Color = Color(1.0, 0.62, 0.25)

const AUDIO := preload("res://scripts/weapon_audio.gd")

## La combustión. Es el único sonido del juego que es un **estado** y no un evento:
## dura mientras el jugador tenga el acelerador apretado, así que no puede pasar por
## `WeaponAudio.play`, que instancia una voz por evento y la deja morir.
const FIRE_STREAM := preload("res://audio/loop/jetpack.wav")

## El encendido y el apagado. Son eventos, pero cuelgan de la mochila y no pasan por
## `WeaponAudio.play` porque tienen que viajar con el que vuela: medio segundo a
## velocidad de jetpack son cientos de píxeles.
const START_STREAM := preload("res://audio/loop/jetpack_start.wav")
const STOP_STREAM := preload("res://audio/loop/jetpack_stop.wav")
const START_VOLUME_DB: float = -5.0
const STOP_VOLUME_DB: float = -7.0

## Cuánto tuvo que arder para que el apagado se note. Volar a toquecitos es lo normal,
## y sin esto cada toque dispara encendido y apagado y suena a ametralladora de gas.
const STOP_MIN_BURN: float = 0.25

## Cada cuánto como mucho suena un encendido, por lo mismo.
const START_COOLDOWN: float = 0.3

## El motor levanta presión: arranca más grave y llega a su tono. Sin esto el loop
## aparece ya a pleno, que es lo que delata que es un archivo que alguien prendió.
const SPOOL_PITCH: float = 0.8
const SPOOL_TIME: float = 0.35

## [b]El jetpack propio es el sonido más constante del juego y estaba tan bajo como
## una pisada.[/b] Con -12 dB sobre un sample de -18 dB de energía, el motor que
## llevás en la espalda salía a -30 dBFS: audible en un medidor y no en una partida,
## con disparos a -1 dB de por medio. Un cohete atado al cuerpo tiene que estar
## presente sin tapar nada, y por eso además es continuo y no un golpe: se lo
## escucha por su duración, no por su pico.
const FIRE_VOLUME_DB: float = -5.0
const FIRE_MAX_DISTANCE: float = 900.0
const FIRE_ATTENUATION: float = 1.3

## Cuánto tarda en levantar y en apagarse, en segundos.
##
## [b]Asimétrico y a propósito.[/b] Una combustión prende de golpe —hay una válvula
## que se abre— y se apaga con inercia, porque queda gas quemándose. Con el mismo
## número en los dos lados suena a que alguien mueve un fader.
const FADE_IN: float = 0.06
const FADE_OUT: float = 0.22

## Por debajo de esto se considera apagado y se detiene la reproducción: un
## AudioStreamPlayer a -60 dB no se escucha pero se sigue procesando.
const SILENCE_DB: float = -40.0

@onready var _flame: CPUParticles2D = $Flame

var _fire: AudioStreamPlayer2D = null
var _start: AudioStreamPlayer2D = null
var _stop: AudioStreamPlayer2D = null

## Presión del motor en [0, 1], cuánto lleva ardiendo, y cuánto falta para que otro
## encendido pueda sonar.
var _spool: float = 0.0
var _burn_time: float = 0.0
var _start_wait: float = 0.0
var _was_thrusting: bool = false

## Cuánto pesa el fuego ahora, en [0, 1]. Es el que sube y baja con los fundidos.
var _fire_level: float = 0.0
var _thrusting: bool = false

## Si el fuego está dentro del alcance del oyente.
func _audible() -> bool:
	var camera := get_viewport().get_camera_2d() if is_inside_tree() else null
	if camera == null:
		return false

	return global_position.distance_to(camera.get_screen_center_position()) < FIRE_MAX_DISTANCE


## Si el loop está sonando.
##
## [b]Se lleva acá y no se le pregunta a `AudioStreamPlayer2D.playing`, y eso era un
## bug de verdad.[/b] Godot deja de reproducir una fuente 2D que quedó fuera de
## `max_distance`, así que `playing` vuelve false sola: usándola como estado, el
## `if not playing: play()` la relanzaba **en cada cuadro** —1639 veces en quince
## segundos, medido— y en cuanto el jugador se acercaba, eso se escucha como un
## fuego tartamudo en vez de continuo. `playing` describe si hay una voz asignada;
## lo que hace falta saber es si el jetpack está prendido, que es otra cosa.
var _burning: bool = false


## Prende o apaga el fuego. Lo llama el rig en cada tick de red con el estado de
## la simulación; se filtra el valor repetido porque reiniciar un emisor cada
## tick corta las partículas que ya estaban vivas y el fuego titila.
func set_thrusting(thrusting: bool) -> void:
	_thrusting = thrusting

	if _flame == null or _flame.emitting == thrusting:
		return

	_flame.emitting = thrusting


var _jets: Array[ShaderMaterial] = []
var _light: PointLight2D = null

## Cuánto arde, en [0, 1], y para dónde lo tira el aire.
var _burn: float = 0.0
var _lean: float = 0.0
var _last_x: float = 0.0


func _ready() -> void:
	if Kit.enabled():
		material = Kit.pixel_material()
		texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		_build_jets()

	# Con `--sin-efectos` no hay fuego que suene: el loop no se crea siquiera, que es
	# lo que hace que la prueba sea limpia. Ver [Presentation.extras].
	if not Presentation.extras():
		return

	# El loop se arma acá y no en la escena porque hay que marcarle el bucle al
	# stream: importado queda como una muestra suelta, y sin bucle la combustión
	# duraría un segundo y medio y se apagaría con el jugador todavía volando.
	_make_loop(FIRE_STREAM)

	_fire = _voice(FIRE_STREAM)
	_start = _voice(START_STREAM)
	_stop = _voice(STOP_STREAM)

	set_process(true)


func _voice(stream: AudioStream) -> AudioStreamPlayer2D:
	var voice := AudioStreamPlayer2D.new()
	voice.stream = stream
	voice.max_distance = FIRE_MAX_DISTANCE
	voice.attenuation = FIRE_ATTENUATION
	voice.volume_db = SILENCE_DB
	add_child(voice)
	return voice


func _build_jets() -> void:
	for nozzle in NOZZLES:
		var jet := ColorRect.new()
		jet.mouse_filter = Control.MOUSE_FILTER_IGNORE
		jet.size = JET_SIZE
		jet.position = nozzle - Vector2(JET_SIZE.x * 0.5, 0.0)
		var look := ShaderMaterial.new()
		if _shader == null:
			_shader = load(CHORRO)
		look.shader = _shader
		look.set_shader_parameter("tam", JET_SIZE)
		look.set_shader_parameter("semilla", nozzle.x * 3.7 + 50.0)
		jet.material = look
		add_child(jet)
		_jets.append(look)

	_light = PointLight2D.new()
	_light.texture = Flash.light_texture()
	_light.texture_scale = 2.0
	_light.color = Color(1.0, 0.58, 0.26)
	_light.height = 34.0
	_light.position = Vector2(0, 26)
	_light.visible = false
	add_child(_light)
	_last_x = global_position.x


func _advance_jets(delta: float) -> void:
	_burn = move_toward(_burn, 1.0 if _thrusting else 0.0, delta * (12.0 if _thrusting else 6.0))
	# La velocidad sale de cuánto se movió el dibujo: la mochila no conoce al jugador.
	var speed := (global_position.x - _last_x) / maxf(delta, 0.001)
	_last_x = global_position.x
	# El rig se espeja, así que el viento se pasa al lado del cuerpo.
	var side := signf(global_transform.determinant())
	_lean = lerpf(_lean, clampf(-speed * side / 420.0, -1.0, 1.0), minf(1.0, delta * 10.0))
	for look in _jets:
		look.set_shader_parameter("fuerza", _burn)
		look.set_shader_parameter("viento", _lean)

	# Una luz no hereda el desvanecido: hay que aplicárselo, o delata a quien se fue.
	var shown := _shown()
	_light.visible = _burn > 0.0 and shown > 0.0
	_light.energy = JET_LIGHT * _burn * shown * randf_range(0.88, 1.0)


## Cuánto se está viendo al personaje que lleva esto, multiplicando a los padres.
func _shown() -> float:
	var alpha := 1.0
	var node: Node = self
	while node is CanvasItem:
		alpha *= (node as CanvasItem).modulate.a
		node = node.get_parent()

	return alpha


## Le marca el bucle al stream.
##
## [b]`loop_mode` solo no alcanza, y esto costó encontrarlo.[/b] Un AudioStreamWAV
## importado con el bucle apagado viene además con `loop_end` en 0, así que ponerle
## `LOOP_FORWARD` y nada más deja un bucle de largo cero: el stream se reproduce una
## vez, termina a los 1,55 s y no vuelve. Y como el arranque ocurre una sola vez, el
## fuego quedaba mudo para siempre después del primer segundo y medio — con el nivel
## en 1,00 y `playing` en false, que es exactamente lo que se midió.
##
## Se hace en código y no en las opciones de importación a propósito: estos archivos
## son placeholders y los va a reemplazar alguien con sonidos de banco, que
## probablemente no traigan metadatos de bucle. Marcándolo acá, cualquier `.wav` que
## se ponga en su lugar loopea igual.
##
## Con `as` y no con `is`: el tipo del preload lo resuelve el importador, así que en
## un proceso que todavía no importó el audio esto es un AudioStream pelado y un `is`
## ahí no compila. Lo que no sea un WAV queda en null y no pasa nada.
static func _make_loop(stream: AudioStream) -> void:
	var wav := stream as AudioStreamWAV
	if wav == null or wav.loop_mode == AudioStreamWAV.LOOP_FORWARD:
		return

	wav.loop_begin = 0
	# El final se calcula en cuadros a partir del largo real: con la compresión QOA
	# el arreglo de datos ya no son muestras y no se puede contar de ahí.
	wav.loop_end = maxi(0, roundi(wav.get_length() * wav.mix_rate))
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD


## Los fundidos del fuego, y su atenuación por altura.
##
## [b]La penalización por altura se recalcula por cuadro, al revés que en los
## sonidos de un solo golpe.[/b] Un impacto dura 150 ms y se le calcula una vez al
## nacer; el jetpack dura lo que dure el vuelo, y justamente lo que hace es
## **cambiar de altura**. Calculada una sola vez, un jugador que despega al lado
## tuyo se seguiría escuchando igual de cerca treinta metros más arriba.
func _process(delta: float) -> void:
	if not _jets.is_empty():
		_advance_jets(delta)

	if _fire == null:
		return

	_advance_edges(delta)

	var rate := 1.0 / (FADE_IN if _thrusting else FADE_OUT)
	_fire_level = move_toward(_fire_level, 1.0 if _thrusting else 0.0, delta * rate)

	if _fire_level <= 0.0:
		if _burning:
			_fire.stop()
			_burning = false
			_spool = 0.0

		return

	# [b]Se reintenta el arranque, pero solo si el sonido podría escucharse.[/b] Godot
	# suelta la voz de una fuente 2D que quedó fuera de alcance, así que `playing`
	# vuelve false sola y hay dos formas de equivocarse: relanzar siempre —y
	# tartamudear cada cuadro en cuanto alguien se acerca— o no relanzar nunca, y
	# entonces un jetpack que se fue lejos y volvió ya no suena más. La distancia al
	# oyente separa los dos casos: dentro del alcance, un relanzamiento produce
	# sonido y corresponde; afuera no produce nada y no corresponde.
	#
	# Arranca en un punto al azar: dos jugadores que despegan juntos con el mismo loop
	# en fase no suenan a dos motores, suenan a uno más fuerte y metálico.
	if not _burning or (not _fire.playing and _audible()):
		_fire.play(randf() * FIRE_STREAM.get_length())
		_burning = true

	_spool = move_toward(_spool, 1.0 if _thrusting else 0.0, delta / SPOOL_TIME)
	_fire.pitch_scale = lerpf(SPOOL_PITCH, 1.0, _spool)

	# El nivel entra en dB y no como multiplicador lineal: el oído escucha dB, y un
	# fundido lineal se oye como que salta al principio y se arrastra al final.
	_fire.volume_db = (
		lerpf(SILENCE_DB, FIRE_VOLUME_DB, _fire_level)
		+ AUDIO.muffle_db(self, global_position)
	)


## El encendido y el apagado, en el cuadro en que cambia el acelerador.
func _advance_edges(delta: float) -> void:
	_start_wait = maxf(0.0, _start_wait - delta)
	if _thrusting:
		_burn_time += delta

	if _thrusting == _was_thrusting:
		return

	_was_thrusting = _thrusting
	if _thrusting:
		_burn_time = 0.0
		_stop.stop()
		if _start_wait <= 0.0:
			_start_wait = START_COOLDOWN
			_play_edge(_start, START_VOLUME_DB)
	elif _burn_time >= STOP_MIN_BURN:
		_play_edge(_stop, STOP_VOLUME_DB)


func _play_edge(voice: AudioStreamPlayer2D, volume_db: float) -> void:
	voice.volume_db = volume_db + AUDIO.muffle_db(self, global_position)
	voice.pitch_scale = randf_range(0.95, 1.05)
	voice.play()


func _draw() -> void:
	if Kit.enabled():
		draw_texture_rect(Kit.lit("p_jetpack"), Rect2(-15, -16, 30, 32), false)
		return

	# Dos tanques pegados a la espalda y las toberas mirando abajo.
	draw_rect(Rect2(Vector2(-7, -9), Vector2(6, 17)), BODY)
	draw_rect(Rect2(Vector2(1, -9), Vector2(6, 17)), BODY)
	draw_rect(Rect2(Vector2(-7, -11), Vector2(14, 3)), TRIM)
	draw_rect(Rect2(Vector2(-5, 8), Vector2(3, 4)), TRIM)
	draw_rect(Rect2(Vector2(2, 8), Vector2(3, 4)), TRIM)
