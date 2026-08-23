extends Node2D
## Fogonazo de una explosión. Es puramente visual: el daño ya lo repartió el
## servidor antes de anunciar esto (ver `Bullet._blast_victims`).
##
## Se dibuja a mano en vez de con partículas para que el radio que se ve sea
## exactamente el radio que hace daño. En una etapa de ajustar números eso vale
## más que el efecto: si el círculo miente, ajustar el radio a ojo es imposible.

## Cuánto dura la animación. Corta a propósito: una explosión que se queda en
## pantalla tapa lo que pasa después, que es justamente cuando hay que reaccionar.
const DURATION: float = 0.45

const CORE: Color = Color(1.0, 0.92, 0.6)
const EDGE: Color = Color(1.0, 0.45, 0.15)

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


func _process(delta: float) -> void:
	_age += delta
	if _age >= DURATION:
		queue_free()
		return

	queue_redraw()


func _draw() -> void:
	var t := clampf(_age / DURATION, 0.0, 1.0)

	# La bola crece rápido al principio y se frena, que es como se lee una
	# expansión. Lineal parece un círculo escalando.
	var grown := radius * sqrt(t)
	var fade := 1.0 - t

	draw_circle(Vector2.ZERO, grown, Color(EDGE, 0.35 * fade))
	draw_circle(Vector2.ZERO, grown * 0.55, Color(CORE, 0.65 * fade))

	# El contorno del radio real, quieto y del tamaño exacto que hace daño. Es lo
	# que permite ajustar `explosion_radius` mirando la pantalla.
	draw_arc(Vector2.ZERO, radius, 0.0, TAU, 48, Color(EDGE, 0.7 * fade), 2.0, true)
