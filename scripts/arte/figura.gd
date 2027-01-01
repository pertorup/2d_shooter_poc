extends CanvasGroup
## El personaje con su arte: dibuja todas las partes del rig como una sola figura.
##
## [b]No anima nada.[/b] La pose la sigue resolviendo [PlayerRig] sobre los mismos
## nodos de siempre; esto lee dónde quedó cada parte y le dibuja encima la suya. Por
## eso los hitboxes, la IK y las comprobaciones no se enteran de que hay arte.
##
## Es un grupo por dos motivos: el grano grueso se aplica sobre la figura ya armada
## (ver figura.gdshader), y al desvanecerse un rival se desvanece entero en vez de
## dejar ver un brazo a través del torso.
##
## Las partes se dibujan acá, en orden, y no cada una en su nodo: un CanvasGroup no
## junta a los hijos que tienen otro `z_index`, y el rig usa uno distinto por parte.

const Kit := preload("res://scripts/arte/kit.gd")
const Manchado := preload("res://scripts/gore/manchado.gd")

const SHADER := "res://resources/arte/personaje/figura.gdshader"

## Dibujo de cada parte: imagen, dónde cae su articulación adentro de la imagen, y
## cuánto girarla. Los miembros que cuelgan se modelaron verticales y el hueso va
## por su +X, de ahí el cuarto de vuelta. Los orígenes son los de personaje.py.
const PIECES: Dictionary = {
	&"Head": ["p_cabeza", Vector2(12, 17), 0.0],
	&"Torso": ["p_torso", Vector2(18, 6), -PI * 0.5],
	&"FrontArm": ["p_brazo", Vector2(6, 7), 0.0],
	&"BackArm": ["p_brazo", Vector2(6, 7), 0.0],
	&"FrontForearm": ["p_antebrazo", Vector2(5, 6), 0.0],
	&"BackForearm": ["p_antebrazo", Vector2(5, 6), 0.0],
	&"FrontLeg": ["p_muslo", Vector2(8, 5), -PI * 0.5],
	&"BackLeg": ["p_muslo", Vector2(8, 5), -PI * 0.5],
	&"FrontShin": ["p_pierna", Vector2(8, 5), -PI * 0.5],
	&"BackShin": ["p_pierna", Vector2(8, 5), -PI * 0.5],
	&"FrontFoot": ["p_pie", Vector2(5, 5), 0.0],
	&"BackFoot": ["p_pie", Vector2(5, 5), 0.0],
}

## La mano de adelante adentro de la imagen de un arma.
const WEAPON_GRIP: Vector2 = Vector2(24, 12)

## Hasta dónde llega el caño dibujado de cada arma, medido desde esa mano. Si la
## configuración cambia `sprite_size`, el dibujo se estira para que la boca siga
## cayendo donde sale el fogonazo.
const WEAPON_REACH: Dictionary = {
	"pistola": 16.0, "smg": 22.0, "escopeta": 26.0, "rifle": 28.0, "rocket": 34.0,
	"hacha": 32.0, "motosierra": 36.0, "cuchilla": 20.0, "katana": 42.0,
	"lanzallamas": 34.0,
	# No son armas: es lo que se ve en la mano al curarse. Ver botin/curas.gd.
	"jeringa": 21.0, "botiquin": 21.0,
}

## Cuánto se apagan los miembros del lado de atrás, para despegarlos del cuerpo.
const BACK_DARKEN: float = 0.42

## Y el brazo de adelante, apenas: es del mismo color que el pecho que tiene detrás.
const ARM_DARKEN: float = 0.16

## Cuánto del color del jugador lleva el contorno. Es lo que lo recorta de noche.
const OUTLINE_TINT: float = 0.5

var _look: ShaderMaterial = null

var _canvas: Node2D = null
var _parts: Array[BodyPart] = []
var _weapon: BodyPart = null
var _weapon_id: String = ""
var _tint: Color = Color.WHITE

## La sangre que lleva encima.
var _blood := Manchado.new()


## [param parts] son las partes del rig por nombre; [param weapon], el arma.
func setup(parts: Dictionary, weapon: BodyPart) -> void:
	name = "Figura"
	fit_margin = 6.0
	clear_margin = 6.0
	_look = make_look(_tint)
	material = _look

	_weapon = weapon
	for part_name: StringName in PIECES:
		if parts.has(part_name):
			_parts.append(parts[part_name])
	_parts.append(weapon)

	var depth: Dictionary = {}
	for i in _parts.size():
		depth[_parts[i]] = _depth(_parts[i]) * 100 + i
		_parts[i].drawn_elsewhere = true
	_parts.sort_custom(func(a: BodyPart, b: BodyPart) -> bool: return depth[a] < depth[b])

	_canvas = Node2D.new()
	_canvas.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_canvas.draw.connect(_draw_figure)
	add_child(_canvas)


func set_tint(color: Color) -> void:
	_tint = color
	_look.set_shader_parameter("contorno", _outline(color))
	refresh()


## El material de una figura del color [param color]. Lo usa también el cadáver.
static func make_look(color: Color) -> ShaderMaterial:
	var look := ShaderMaterial.new()
	look.shader = load(SHADER)
	look.set_shader_parameter("contorno", _outline(color))
	return look


static func _outline(color: Color) -> Color:
	return Color(color.darkened(1.0 - OUTLINE_TINT), 0.95)


## Mancha de sangre lo que haya cerca de [param at], en coordenadas globales.
func stain(at: Vector2, radius: float) -> void:
	for part in _parts:
		if part == _weapon or part.texture != null:
			continue

		var piece: Array = PIECES[part.name]
		var art := Kit.piece(piece[0])
		var pixel: Vector2 = _matrix(part).affine_inverse() * at + piece[1]
		if art != null and Rect2(Vector2.ZERO, art.get_size()).grow(radius).has_point(pixel):
			_blood.splat(part.name, piece[0], pixel, radius)

	refresh()


## Entrega la sangre que llevaba encima y queda limpio.
func take_blood() -> Manchado:
	var taken := _blood
	_blood = Manchado.new()
	refresh()
	return taken


## Dónde está y cómo se dibuja cada parte en este instante, de atrás para adelante. Es
## de lo que se arma un cadáver: ver scripts/gore/cadaver.gd.
func snapshot() -> Array[Dictionary]:
	var parts: Array[Dictionary] = []
	for part in _parts:
		var entry := {
			"name": part.name, "matrix": _matrix(part), "size": part.part_size,
			"joint": part.global_position,
			"center": part.global_transform * part.placeholder_rect().get_center(),
			"angle": part.global_transform.x.angle(),
		}
		if part == _weapon:
			if not WEAPON_REACH.has(_weapon_id):
				continue
			entry["name"] = &"Weapon"
			entry["image"] = "w_" + _weapon_id
			entry["origin"] = WEAPON_GRIP
			entry["dark"] = 0.0
			entry["matrix"] = part.global_transform * _weapon_stretch()
		else:
			entry["image"] = PIECES[part.name][0]
			entry["origin"] = PIECES[part.name][1]
			entry["dark"] = _darkness(part)
		parts.append(entry)

	return parts


## De la imagen de una parte (con su articulación en el origen) al mundo.
func _matrix(part: BodyPart) -> Transform2D:
	return part.global_transform * Transform2D(PIECES[part.name][2], Vector2.ZERO) if part != _weapon else part.global_transform


func _weapon_stretch() -> Transform2D:
	var stretch := _weapon.part_size.x / float(WEAPON_REACH[_weapon_id])
	return Transform2D(0.0, Vector2.ONE * stretch, 0.0, Vector2.ZERO)


static func _darkness(part: BodyPart) -> float:
	if String(part.name).begins_with("Back"):
		return BACK_DARKEN
	return ARM_DARKEN if part.name == &"FrontArm" else 0.0


func set_weapon_id(id: String) -> void:
	_weapon_id = id
	refresh()


func refresh() -> void:
	if _canvas == null:
		return

	# La figura se compone siempre opaca y recién después se desvanece entera. Godot
	# les pasa el desvanecido del rig también a los hijos del grupo, así que acá se
	# compensa: si no, con un rival casi oculto el borde queda por debajo del umbral
	# de figura.gdshader y el cuerpo se cae a pedazos en vez de atenuarse.
	var fade := (get_parent() as CanvasItem).modulate.a
	_canvas.self_modulate.a = 1.0 / maxf(fade, 0.01)
	_canvas.queue_redraw()


## z del rig hacia abajo, sumando padres, como lo resuelve el motor.
func _depth(node: Node2D) -> int:
	var total := 0
	var at := node
	while at != null and at != get_parent():
		total += at.z_index
		at = at.get_parent() as Node2D

	return total


func _draw_figure() -> void:
	var to_local_space := global_transform.affine_inverse()
	for part in _parts:
		# Una skin con arte propio se dibuja sola: ver PlayerRig.apply_skin.
		if part.texture != null:
			continue

		if part == _weapon:
			_draw_weapon(to_local_space * part.global_transform)
			continue

		var piece: Array = PIECES[part.name]
		_canvas.draw_set_transform_matrix(to_local_space * _matrix(part))
		draw_piece(_canvas, piece[0], piece[1], _tint, _darkness(part), _blood.texture(part.name))


func _draw_weapon(base: Transform2D) -> void:
	_canvas.draw_set_transform_matrix(base)
	if not WEAPON_REACH.has(_weapon_id):
		# Un arma agregada por configuración no tiene dibujo: queda el rectángulo.
		_canvas.draw_rect(_weapon.placeholder_rect(), _weapon.self_modulate)
		return

	_canvas.draw_set_transform_matrix(base * _weapon_stretch())
	draw_piece(_canvas, "w_" + _weapon_id, WEAPON_GRIP, _tint, 0.0, null)


## Una parte: el cuerpo, la capa del color del jugador y la sangre encima.
static func draw_piece(
	canvas: CanvasItem, image: String, origin: Vector2, tint: Color, dark: float, blood: Texture2D
) -> void:
	var body := Kit.piece(image)
	if body == null:
		return

	var at := Rect2(-origin, body.get_size())
	canvas.draw_texture_rect(body, at, false, Color.WHITE.darkened(dark))
	var team := Kit.piece(image + "_t")
	if team != null:
		canvas.draw_texture_rect(team, at, false, tint.darkened(dark))
	if blood != null:
		canvas.draw_texture_rect(blood, at, false, Color.WHITE.darkened(dark * 0.6))
