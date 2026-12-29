extends Node2D
## Fogonazo de una explosión. Es puramente visual: el daño ya lo repartió el
## servidor antes de anunciar esto (ver `Bullet._blast_victims`).
##
## La forma la hace explosion.gdshader: fuego, onda y humo en la grilla de 2 px.
## [b]La onda se detiene en el radio exacto que hace daño[/b], y eso no es adorno: si
## lo que se ve mintiera, ajustar `explosion_radius` mirando la pantalla sería
## imposible y el jugador no podría aprender hasta dónde llega.

const Chispas := preload("res://scripts/efectos/chispas.gd")
const Debris := preload("res://scripts/falling_debris.gd")
const Flash := preload("res://scripts/muzzle_flash.gd")
const SHADER := "res://resources/arte/efectos/explosion.gdshader"

## Queda en memoria: si se suelta entre un uso y otro, Godot la vuelve a compilar y se
## nota como un tirón. Se carga recién al dibujar, para que el servidor no la toque.
static var _shader: Shader = null

## El fuego se va en medio segundo, porque una explosión que se queda en pantalla
## tapa lo que pasa después. Lo que sigue hasta acá es humo translúcido.
const DURATION: float = 1.1
const LIGHT_SECONDS: float = 0.42
const LIGHT_ENERGY: float = 2.2

const CHUNKS: int = 6

var _fire: ColorRect = null
var _light: PointLight2D = null

var radius: float = 110.0

## Temblor de pantalla que produce esta explosión, o null para que no tiemble.
##
## Es un recurso compartido y se asigna en la escena (ver `explosion.tscn`), así
## que ajustar el golpe es abrir `resources/shake_explosion.tres` y mover un
## número: no hay que tocar código ni recompilar. El día que una granada quiera un
## temblor distinto, se le pone otro `.tres` y estas líneas no cambian.
@export var shake: ScreenShake = null

var _age: float = 0.0


func _ready() -> void:
	# Por encima del escenario y de los personajes: una explosión tapada por una
	# plataforma no se lee como una explosión.
	z_index = 100

	# Diferido porque quien nos crea escribe la posición **después** de meternos al
	# árbol (ver `Game.play_explosion`), y el temblor depende de a qué distancia
	# ocurrió: pedido acá y ahora, mediría desde el origen del mapa.
	_request_shake.call_deferred()
	# El estampido tiene el mismo problema de orden y la misma solución: también
	# depende de dónde ocurrió, para atenuarlo por distancia y por altura.
	_play_boom.call_deferred()
	_build.call_deferred()


const AUDIO := preload("res://scripts/weapon_audio.gd")


## El estampido.
##
## [b]Es el único sonido del juego que no depende de contra qué pegó.[/b] Una
## explosión no consulta el material de la pared: pegue en chapa, en madera o en el
## aire, suena a explosión. Por eso la categoría `blast` tiene un solo evento — y
## por eso un proyectil explosivo se saltea el sonido de impacto por material (ver
## `Bullet._play_impact`).
func _play_boom() -> void:
	AUDIO.play(get_parent(), global_position, AUDIO.BLAST, AUDIO.EXPLOSION)


## Le pide el temblor a la cámara que está mirando, si hay alguna.
##
## [b]Se le pregunta al viewport en vez de buscar al jugador propio.[/b] La cámara
## encendida es, por definición, la que el jugador está viendo: un servidor
## dedicado no tiene ninguna y acá no hace nada, y el día que haya cámara de
## espectador o de repetición el temblor la sigue sin que haya que enterarse.
##
## La fuerza sale de la distancia entre la explosión y lo que se ve, así que un
## cohete a los pies sacude y uno en la otra punta del mapa no: el temblor informa
## dónde pasó algo, que es la mitad de para qué sirve.
func _request_shake() -> void:
	if shake == null:
		return

	var camera := get_viewport().get_camera_2d()
	if camera == null or not camera.has_method("play"):
		return

	camera.play(shake, shake.strength_at(
		global_position.distance_to(camera.get_screen_center_position())
	))


func _build() -> void:
	var side := ceilf(radius * 2.5 / 4.0) * 4.0
	_fire = ColorRect.new()
	_fire.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fire.size = Vector2(side, side)
	_fire.position = -_fire.size * 0.5
	var look := ShaderMaterial.new()
	if _shader == null:
		_shader = load(SHADER)
	look.shader = _shader
	look.set_shader_parameter("lado", side)
	look.set_shader_parameter("radio", radius)
	look.set_shader_parameter("semilla", randf())
	_fire.material = look
	add_child(_fire)

	_light = PointLight2D.new()
	_light.texture = Flash.light_texture()
	_light.texture_scale = radius * 4.2 / float(Flash.LIGHT_TEXTURE_SIZE)
	_light.color = Color(1.0, 0.6, 0.28)
	_light.energy = LIGHT_ENERGY
	_light.height = 60.0
	add_child(_light)

	var embers := Chispas.new()
	embers.life = 0.95
	embers.streak = 0.012
	add_sibling(embers)
	embers.global_position = global_position
	embers.z_index = 101
	embers.burst(34, Vector2.UP, TAU, radius * 1.2, radius * 5.0, 0.35)

	for i in CHUNKS:
		if not Debris.has_room():
			break
		var chunk := Debris.new()
		chunk.part_size = Vector2(4, 4) if i % 2 == 0 else Vector2(6, 2)
		chunk.color = Color(0.3, 0.3, 0.33)
		chunk.hot = 0.7
		chunk.bounce = 0.35
		chunk.z_index = 90
		chunk.launch(Vector2.UP.rotated(randf_range(-1.4, 1.4)), randf_range(220.0, 520.0), randf_range(-14.0, 14.0))
		add_sibling(chunk)
		chunk.global_position = global_position


func _process(delta: float) -> void:
	_age += delta
	if _age >= DURATION:
		queue_free()
		return

	if _fire == null:
		return

	(_fire.material as ShaderMaterial).set_shader_parameter("t", _age)
	var left := maxf(0.0, 1.0 - _age / LIGHT_SECONDS)
	_light.energy = LIGHT_ENERGY * left * left
	_light.visible = left > 0.0
