extends Node2D
## Fogonazo en la punta del caño.
##
## Existe por dos motivos, y el segundo importa más que el primero. Uno: sin un
## destello, un arma automática se ve igual disparando que sin disparar. Dos: es
## el consumidor de las señales de `weapon.gd`, y una señal sin nadie escuchando
## se rompe en silencio — con esto conectado, si el arma deja de avisar que
## disparó, se nota en la pantalla en el acto.
##
## Cuelga de `PlayerRig.effects_root()`, que está fuera del espejado del cuerpo,
## así que no hay que darle vuelta nada al mirar a la izquierda.

const SHADER := "res://resources/arte/efectos/fogonazo.gdshader"

## Queda en memoria: si se suelta entre un uso y otro, Godot la vuelve a compilar y se
## nota como un tirón. Se carga recién al dibujar, para que el servidor no la toque.
static var _shader: Shader = null

const DURATION: float = 0.07

## La luz dura un poco más que el dibujo.
##
## No es un descuido: el destello es una forma nítida y a 60 ms ya se leyó, pero una
## luz que aparece y desaparece en el mismo cuadro no se percibe como un fogonazo
## sino como un parpadeo del monitor. Con este margen queda el "pop" de luz sobre
## el escenario después de que el triángulo se apagó, que es lo que hace que un
## tiroteo en una zona oscura se vea.
const LIGHT_DURATION: float = 0.11

## Energía en el pico.
##
## [b]Chica, y medida.[/b] Con 1.35 el destello lavaba el color del propio tirador
## hasta dejarlo casi blanco, y el color es justamente cómo se distingue un
## personaje de otro en este juego. A 0.95 se ve el golpe de luz sobre el escenario
## y el personaje sigue siendo de su color.
const LIGHT_ENERGY: float = 0.95

var _age: float = 0.0
var _size: float = 7.0

@export var color: Color = Color(1.0, 0.88, 0.55)

var _light: PointLight2D = null
var _star: ColorRect = null


## [param scale_hint] sale del tamaño del sprite del arma: el fogonazo de la
## escopeta tiene que leerse más grande que el de la pistola sin tener que
## configurar uno por arma.
func setup(at: Vector2, angle: float, scale_hint: float) -> void:
	global_position = at
	global_rotation = angle
	_size = clampf(scale_hint * 0.42, 5.0, 16.0)

	_light = _make_light(_size)
	add_child(_light)

	# El cuadro no gira con el tiro: gira la forma adentro del shader, y así los
	# píxeles quedan derechos como los del resto.
	var side := ceilf(_size * 8.0 / 4.0) * 4.0
	_star = ColorRect.new()
	_star.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_star.size = Vector2(side, side)
	_star.pivot_offset = _star.size * 0.5
	_star.position = -_star.size * 0.5
	_star.rotation = -global_rotation
	var look := ShaderMaterial.new()
	if _shader == null:
		_shader = load(SHADER)
	look.shader = _shader
	look.set_shader_parameter("lado", side)
	look.set_shader_parameter("escala", _size)
	look.set_shader_parameter("angulo", angle)
	look.set_shader_parameter("semilla", randf() * 90.0)
	_star.material = look
	add_child(_star)


## La luz del disparo.
##
## Es la misma receta que el aura del personaje en `player.tscn`: un PointLight2D
## con un degradé radial, que es lo que Light2D necesita —sin textura no ilumina
## nada—. El radio sale del tamaño del arma, igual que el destello, así que la
## escopeta alumbra más que la pistola sin configurar una luz por arma.
func _make_light(size: float) -> PointLight2D:
	var light := PointLight2D.new()
	light.texture = light_texture()
	light.color = color
	light.energy = LIGHT_ENERGY
	# Sin altura, una superficie con relieve que mira de frente queda a oscuras.
	light.height = 30.0
	# La textura mide LIGHT_TEXTURE_SIZE, así que su radio dibujado es la mitad por
	# la escala. El factor deja la pistola en ~55 px y la escopeta en ~90.
	light.texture_scale = size * 0.13
	# Un poco por delante de la boca del caño, no encima. Centrada en el caño, la
	# mitad de la luz caía sobre el pecho del que dispara y le lavaba el color;
	# corrida hacia adelante ilumina lo que el tiro va a atravesar, que además es
	# hacia donde el jugador está mirando. El nodo ya está girado hacia el disparo,
	# así que +X local es "adelante" sin tener que calcular nada.
	light.position = Vector2(size * 1.6, 0.0)
	# La luz no se gira: es radial, y girarla solo obligaría a recalcularla.
	light.rotation = -global_rotation
	return light


const LIGHT_TEXTURE_SIZE: int = 128

## El degradé se arma una sola vez para todo el proceso.
##
## Se comparte entre todos los fogonazos de todos los personajes: es una textura de
## 128x128 que no cambia nunca, y armar una por disparo sería asignar y subir a la
## GPU 15 texturas por segundo por cada jugador con la SMG en la mano.
static var _light_texture: GradientTexture2D = null


static func light_texture() -> GradientTexture2D:
	if _light_texture != null:
		return _light_texture

	var gradient := Gradient.new()
	gradient.set_color(0, Color(1, 1, 1, 1))
	gradient.set_color(1, Color(1, 1, 1, 0))

	_light_texture = GradientTexture2D.new()
	_light_texture.gradient = gradient
	_light_texture.width = LIGHT_TEXTURE_SIZE
	_light_texture.height = LIGHT_TEXTURE_SIZE
	_light_texture.fill = GradientTexture2D.FILL_RADIAL
	_light_texture.fill_from = Vector2(0.5, 0.5)
	_light_texture.fill_to = Vector2(1.0, 0.5)
	return _light_texture


func _process(delta: float) -> void:
	_age += delta
	if _age >= maxf(DURATION, LIGHT_DURATION):
		queue_free()
		return

	if _light != null:
		# Cae al cuadrado: la caída lineal se ve como una luz que baja de intensidad,
		# y un fogonazo es un golpe que se apaga.
		var left := 1.0 - clampf(_age / LIGHT_DURATION, 0.0, 1.0)
		_light.energy = LIGHT_ENERGY * left * left

	if _star != null:
		_star.visible = _age < DURATION
		(_star.material as ShaderMaterial).set_shader_parameter("t", clampf(_age / DURATION, 0.0, 1.0))
