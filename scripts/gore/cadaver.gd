extends Node2D
## Un cuerpo caído: los mismos dibujos del personaje, movidos por la física.
##
## Arranca exactamente en la pose que tenía el personaje al morir —se le copia parte por
## parte, ver `Figura.snapshot`— y desde ahí cae (ver trapo.gd). **Una muerte se
## diferencia de otra por qué uniones faltan**: sin ninguna, los miembros vuelan; sin la
## del brazo, vuela el brazo.
##
## [b]No existe para nadie más que para quien mira.[/b] No hay ningún cuerpo de física,
## así que ni las balas ni los personajes lo encuentran, y dos pantallas pueden mostrar
## caídas distintas sin que importe.

const Figura := preload("res://scripts/arte/figura.gd")
const Kit := preload("res://scripts/arte/kit.gd")
const Manchado := preload("res://scripts/gore/manchado.gd")
const Llamas := preload("res://scripts/fuego/llamas.gd")
const Muerte := preload("res://scripts/gore/muerte.gd")
const Trapo := preload("res://scripts/gore/trapo.gd")

## Los huesos: qué partes lleva cada uno, de cuál cuelga y cuánto sobresale su punta.
## Va cada uno después del que lo sostiene.
const BONES: Dictionary = {
	&"Torso": {"parts": [&"Torso"]},
	&"Head": {"parts": [&"Head"], "on": &"Torso", "tip": 5.0},
	&"FrontArm": {"parts": [&"FrontArm"], "on": &"Torso", "tip": 2.0},
	&"BackArm": {"parts": [&"BackArm"], "on": &"Torso", "tip": 2.0},
	&"FrontForearm": {"parts": [&"FrontForearm"], "on": &"FrontArm", "tip": 2.0},
	&"BackForearm": {"parts": [&"BackForearm"], "on": &"BackArm", "tip": 2.0},
	&"FrontLeg": {"parts": [&"FrontLeg"], "on": &"Torso", "tip": 3.0},
	&"BackLeg": {"parts": [&"BackLeg"], "on": &"Torso", "tip": 3.0},
	&"FrontShin": {"parts": [&"FrontShin", &"FrontFoot"], "on": &"FrontLeg", "tip": 3.0},
	&"BackShin": {"parts": [&"BackShin", &"BackFoot"], "on": &"BackLeg", "tip": 3.0},
}

const ARMS: Array[StringName] = [&"FrontArm", &"BackArm"]
const LEGS: Array[StringName] = [&"FrontLeg", &"BackLeg"]

## Media caja del torso que apoya en el piso, y cuánto sobresale de ella. Más angosta que
## el dibujo: con el ancho entero quedaba parado como un ladrillo.
const TORSO_HALF := Vector2(10.0, 4.0)
const TORSO_SIZE: float = 3.0

const FLESH: Array[Color] = [Color(0.56, 0.03, 0.05), Color(0.72, 0.16, 0.16), Color(0.36, 0.01, 0.025)]
const BONE: Color = Color(0.86, 0.79, 0.68)

const FADE_SECONDS: float = 0.35

## Pasado este tiempo se deja de simular aunque algo siga temblando.
const FREEZE_AFTER: float = 8.0

## Pide gotas. El cadáver no sabe quién las dibuja.
signal bled(at: Vector2, direction: Vector2, amount: int, spread: float, slow: float, fast: float)
## El torso se quedó quieto acá: es donde va el charco.
signal settled(at: Vector2)

var kind: int = Muerte.BALA

var _group: CanvasGroup = null
var _canvas: Node2D = null
var _tint: Color = Color.WHITE
var _blood: Manchado = null

var _rag := Trapo.new()

## Hueso -> sus puntos: [raíz, punta], o las cuatro esquinas en el torso.
var _points: Dictionary = {}
var _cut: Dictionary = {}

## Lo que se dibuja, de atrás para adelante: {bone, offset, ...lo de Figura.snapshot}.
var _pieces: Array[Dictionary] = []

## Pedazos sueltos: {point, turn, spin} y, además, `cells` y `tone` si es carne o
## `image`, `region` y `matrix` si es un trozo del casco.
var _chunks: Array[Dictionary] = []

## Heridas que siguen soltando sangre: {bone, at, toward, left, of, power, debt}.
var _wounds: Array[Dictionary] = []

var _age: float = 0.0
var _pooled: bool = false
var _leaving: bool = false

## Cuánto tarda en quedar negro el que murió quemado. Arde hasta que se va.
const CHAR_SECONDS: float = 2.2
const FIRE_TALL: float = 58.0
const LICK_TALL: float = 20.0
var _flames: Llamas = null
var _licks: Llamas = null
var _air: float = 1.0


## [param parts] viene de `Figura.snapshot`, ya corrido a donde murió.
## [param hit] es el punto del golpe y [param direction] hacia dónde empujaba.
func setup(
	parts: Array[Dictionary], blood: Manchado, tint: Color, how: int,
	hit: Vector2, direction: Vector2, momentum: Vector2
) -> void:
	kind = how
	_tint = tint
	_blood = blood
	_build_canvas()

	var by_name: Dictionary = {}
	for part in parts:
		by_name[part["name"]] = part

	_choose_cuts(hit)
	_stain_stumps(by_name)

	for bone: StringName in BONES:
		if bone != &"Head" or how != Muerte.CABEZA:
			_add_bone(bone, by_name[bone])
	if by_name.has(&"Weapon"):
		var gun: Dictionary = by_name[&"Weapon"]
		var along: Vector2 = Vector2.from_angle(gun["angle"]) * float(gun["size"].x) * 0.5
		_points[&"Weapon"] = [_rag.add(gun["center"] - along, 3.0), _rag.add(gun["center"] + along, 2.0)]
		_rag.tie(_points[&"Weapon"][0], _points[&"Weapon"][1])
	_limit_joints()

	# El orden de dibujo es el de la figura viva.
	for part in parts:
		var bone := _bone_of(part["name"])
		if _points.has(bone):
			var piece := part.duplicate()
			piece["bone"] = bone
			piece["offset"] = _frame(bone).affine_inverse() * (part["matrix"] as Transform2D)
			_pieces.append(piece)

	_open_wounds(by_name, hit, direction)
	_throw(hit, direction, momentum)
	_rag.pull_inside(get_world_2d().direct_space_state, global_position)
	set_process(kind == Muerte.FUEGO)
	if kind == Muerte.FUEGO:
		_flames = Llamas.new()
		_flames.setup(Vector2(60, FIRE_TALL))
		add_child(_flames)
		move_child(_flames, 0)
		_licks = Llamas.new()
		_licks.setup(Vector2(40, LICK_TALL))
		add_child(_licks)


## El fuego va atrás, para que el cuerpo se recorte en negro, y adelante solo lo lamen unas
## llamas bajas. Suben derecho aunque esté acostado.
func _process(delta: float) -> void:
	var span := Rect2(torso_at(), Vector2.ZERO)
	for bone: StringName in _points:
		if bone != &"Weapon":
			for i: int in _points[bone]:
				span = span.expand(_rag.at[i])
	_flames.global_position = Vector2(span.get_center().x, span.end.y + 4.0)
	_flames.setup(Vector2(span.size.x + 44.0, maxf(FIRE_TALL, span.size.y + 22.0)))
	_flames.burn(self_modulate.a)
	if _air > 0.0:
		# Mientras cae no hay piso del que salga el fuego.
		var feet := Vector2(span.get_center().x, span.end.y)
		var under := get_world_2d().direct_space_state.intersect_ray(
			PhysicsRayQueryParameters2D.create(feet - Vector2(0, 8), feet + Vector2(0, 12), Surface.WORLD_LAYER)
		)
		_air = move_toward(_air, 1.0 if under.is_empty() and not is_resting() else 0.0, delta * 9.0)
		_flames.loosen(_air)
		_licks.loosen(_air)
	_licks.global_position = _flames.global_position + Vector2(0, 2)
	_licks.setup(Vector2(span.size.x + 14.0, LICK_TALL), 0.0, 0.8)
	_licks.burn(self_modulate.a * 0.75)
	(_group.material as ShaderMaterial).set_shader_parameter("quemado", clampf(_age / CHAR_SECONDS, 0.0, 1.0))


## Cuántos huesos siguen unidos al que los sostiene.
func joined_count() -> int:
	var joined := 0
	for bone: StringName in _points:
		if BONES.has(bone) and BONES[bone].has("on") and not _cut.has(bone):
			joined += 1

	return joined


func has_bone(bone: StringName) -> bool:
	return _points.has(bone)


func is_resting() -> bool:
	return _rag.resting


func torso_at() -> Vector2:
	return _frame(&"Torso").origin


## Se va: el jugador volvió a la vida.
func leave() -> void:
	if _leaving:
		return

	_leaving = true
	# Lo que sangre de acá en más ya no lo limpia nadie.
	_wounds.clear()
	var fade := create_tween()
	fade.tween_property(_group, "self_modulate:a", 0.0, FADE_SECONDS)
	fade.parallel().tween_property(self, "self_modulate:a", 0.0, FADE_SECONDS)
	fade.tween_callback(queue_free)


# ---------------------------------------------------------------------------
# Armado
# ---------------------------------------------------------------------------

func _build_canvas() -> void:
	_group = CanvasGroup.new()
	_group.fit_margin = 6.0
	_group.clear_margin = 6.0
	_group.material = Figura.make_look(_tint)
	add_child(_group)
	_canvas = Node2D.new()
	_canvas.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_canvas.draw.connect(_draw_body)
	_group.add_child(_canvas)


func _choose_cuts(hit: Vector2) -> void:
	match kind:
		Muerte.EXPLOSION:
			for bone: StringName in [&"Head"] + ARMS + LEGS:
				_cut[bone] = true
			for bone: StringName in [&"FrontForearm", &"BackForearm", &"FrontShin", &"BackShin"]:
				if randf() < 0.35:
					_cut[bone] = true
		Muerte.ESCOPETA:
			# El miembro que estaba a la altura del golpe.
			var limbs := LEGS if hit.y > global_position.y + 8.0 else ARMS
			_cut[limbs[randi() % limbs.size()]] = true
		Muerte.CORTE:
			# Limpio: una sola cosa, y si el golpe entró alto puede ser la cabeza.
			if hit.y < global_position.y + 2.0 and randf() < 0.5:
				_cut[&"Head"] = true
			else:
				var near := LEGS if hit.y > global_position.y + 8.0 else ARMS
				_cut[near[randi() % near.size()]] = true


func _add_bone(bone: StringName, part: Dictionary) -> void:
	var joint: Vector2 = part["joint"]
	var center: Vector2 = part["center"]
	if bone == &"Torso":
		var corners: Array[int] = []
		var frame := Transform2D(part["angle"], center)
		for corner: Vector2 in [Vector2(-1, -1), Vector2(-1, 1), Vector2(1, -1), Vector2(1, 1)]:
			corners.append(_rag.add(frame * (corner * TORSO_HALF), TORSO_SIZE, 0.35))
		for i in 4:
			for k in range(i + 1, 4):
				_rag.tie(corners[i], corners[k])
		_points[bone] = corners
		return

	var above: StringName = BONES[bone]["on"]
	var root := -1
	if _cut.has(bone):
		root = _rag.add(joint, 2.0)
	elif above == &"Torso":
		root = _rag.add(joint, 1.0, 0.6)
		for corner: int in _points[above]:
			_rag.tie(root, corner)
	else:
		# Codo y rodilla: el mismo punto termina un hueso y empieza el otro.
		root = _points[above][1]

	var tip := _rag.add(center * 2.0 - joint, BONES[bone]["tip"])
	_rag.tie(root, tip)
	_points[bone] = [root, tip]


## Hasta dónde dobla cada unión. Sin esto el cuerpo se hace un bollo en vez de quedar
## tendido.
func _limit_joints() -> void:
	var torso: Array = _points[&"Torso"]
	for bone: StringName in _points:
		if not BONES.has(bone) or _cut.has(bone) or not BONES[bone].has("on"):
			continue

		var tip: int = _points[bone][1]
		var length := _rag.at[_points[bone][0]].distance_to(_rag.at[tip])
		var above: StringName = BONES[bone]["on"]
		if above != &"Torso":
			var upper := _rag.at[_points[above][0]].distance_to(_rag.at[_points[above][1]])
			_rag.keep_apart(_points[above][0], tip, (upper + length) * (0.55 if bone.ends_with("Forearm") else 0.82))
		elif bone == &"Head":
			# De las esquinas de la cintura: el cuello cabecea pero no se pliega.
			_rag.keep_apart(tip, torso[2], TORSO_HALF.x * 2.0 + length * 0.55)
			_rag.keep_apart(tip, torso[3], TORSO_HALF.x * 2.0 + length * 0.55)
		elif LEGS.has(bone):
			_rag.keep_apart(tip, torso[0], TORSO_HALF.x * 2.0 + length * 0.55)
			_rag.keep_apart(tip, torso[1], TORSO_HALF.x * 2.0 + length * 0.55)


static func _bone_of(part_name: StringName) -> StringName:
	for bone: StringName in BONES:
		if (BONES[bone]["parts"] as Array).has(part_name):
			return bone

	return part_name


## Dónde está un hueso ahora.
func _frame(bone: StringName) -> Transform2D:
	var points: Array = _points[bone]
	if points.size() == 4:
		var top := _rag.at[points[0]] + _rag.at[points[1]]
		var bottom := _rag.at[points[2]] + _rag.at[points[3]]
		return Transform2D((bottom - top).angle(), (top + bottom) * 0.25)

	return Transform2D((_rag.at[points[1]] - _rag.at[points[0]]).angle(), _rag.at[points[0]])


# ---------------------------------------------------------------------------
# El golpe
# ---------------------------------------------------------------------------

## Le da a cada pedazo la velocidad con la que sale.
func _throw(hit: Vector2, direction: Vector2, momentum: Vector2) -> void:
	var side := signf(direction.x) if absf(direction.x) > 0.1 else (1.0 if randf() < 0.5 else -1.0)
	var carried := momentum * 0.6

	if kind == Muerte.EXPLOSION:
		# Todo se aleja del estallido, que quedó del lado contrario al empuje.
		var center := global_position - direction * 18.0
		for bone: StringName in _points:
			var away := (_frame(bone).origin - center).normalized()
			var speed := carried + direction * 110.0 + away * randf_range(150.0, 380.0) + Vector2.UP * randf_range(120.0, 320.0)
			_launch(bone, speed * (0.55 if bone == &"Torso" else 1.0), randf_range(-16.0, 16.0))
		_scatter_flesh(9, global_position, direction, 420.0)
		return

	if kind == Muerte.FUEGO:
		# Nada lo empuja: se le doblan las piernas.
		_launch(&"Torso", carried + Vector2(side * 70.0, -20.0), side * 3.0)
		if _points.has(&"Weapon"):
			_launch(&"Weapon", Vector2(side * 50.0, -90.0), randf_range(-6.0, 6.0))
		return

	var push := direction * randf_range(110.0, 190.0) + Vector2.UP * 60.0
	var spin := side * randf_range(3.0, 5.0)
	match kind:
		Muerte.ESCOPETA:
			push = direction * randf_range(290.0, 370.0) + Vector2.UP * 170.0
			spin = side * randf_range(4.0, 6.5)
		Muerte.CABEZA:
			push = direction * 100.0 + Vector2.UP * 40.0
			spin = side * randf_range(4.0, 5.5)

	# El cuerpo entero gira alrededor de los pies: cae como un árbol y no sobre sí mismo.
	var feet := global_position + Vector2(0, 20)
	for i in _rag.at.size():
		_rag.push(i, carried + push + (_rag.at[i] - feet).orthogonal() * -spin, _step())

	if _points.has(&"Weapon"):
		_launch(&"Weapon", Vector2(side * randf_range(20, 90), -110.0), randf_range(-8.0, 8.0))

	if kind == Muerte.ESCOPETA:
		for bone: StringName in _cut:
			_launch(bone, direction * 150.0 + Vector2.UP * randf_range(120.0, 220.0), side * randf_range(8.0, 14.0))
		_scatter_flesh(4, hit, direction, 300.0)
	elif kind == Muerte.CORTE:
		for bone: StringName in _cut:
			_launch(bone, direction * 120.0 + Vector2.UP * randf_range(170.0, 280.0), side * randf_range(8.0, 15.0))
	elif kind == Muerte.CABEZA:
		_scatter_flesh(6, hit, direction, 280.0)


func _launch(bone: StringName, velocity: Vector2, spin: float) -> void:
	var points: Array = _points[bone]
	var center := Vector2.ZERO
	for i: int in points:
		center += _rag.at[i] / points.size()
	for i: int in points:
		_rag.push(i, velocity + (_rag.at[i] - center).orthogonal() * -spin, _step())


static func _step() -> float:
	return 1.0 / Engine.physics_ticks_per_second


## Pedazos de carne, con alguno de hueso.
func _scatter_flesh(amount: int, at: Vector2, direction: Vector2, speed: float) -> void:
	for i in amount:
		_chunks.append(_chunk(at + Vector2(randf_range(-4, 4), randf_range(-4, 4)), direction, speed, {
			"cells": Vector2(randi_range(1, 2), randi_range(1, 2)) * 2.0,
			"tone": BONE if i % 4 == 3 else FLESH[i % FLESH.size()],
		}))


## El casco, partido en cuatro.
func _shatter_head(head: Dictionary, hit: Vector2, direction: Vector2) -> void:
	var art := Kit.piece(head["image"])
	if art == null:
		return

	var half := art.get_size() * 0.5
	var matrix: Transform2D = head["matrix"]
	for i in 4:
		var region := Rect2(Vector2(i % 2, i / 2) * half, half)
		var at := matrix * (region.get_center() - (head["origin"] as Vector2))
		_chunks.append(_chunk(at, (direction + (at - hit).normalized() * 0.8).normalized(), 330.0, {
			"image": head["image"], "region": region,
			"matrix": Transform2D(matrix.x, matrix.y, Vector2.ZERO),
		}))


func _chunk(at: Vector2, direction: Vector2, speed: float, look: Dictionary) -> Dictionary:
	look["point"] = _rag.add(at, 3.0 if look.has("image") else 1.0)
	look["turn"] = 0.0
	look["spin"] = randf_range(-14.0, 14.0)
	_rag.push(look["point"], (
		direction.rotated(randf_range(-0.9, 0.9)) * speed * randf_range(0.35, 1.0)
		+ Vector2.UP * randf_range(60.0, 240.0)
	), _step())
	return look


# ---------------------------------------------------------------------------
# La sangre
# ---------------------------------------------------------------------------

## Los muñones de los dos lados del corte, y el cuello si le volaron la cabeza.
func _stain_stumps(by_name: Dictionary) -> void:
	for bone: StringName in _cut:
		_stain_at(by_name, bone, by_name[bone]["joint"], 3.5)
		_stain_at(by_name, BONES[bone]["on"], by_name[bone]["joint"], 3.5)

	if kind == Muerte.CABEZA:
		_stain_at(by_name, &"Torso", by_name[&"Head"]["joint"], 6.0)
	elif kind == Muerte.EXPLOSION:
		for part: Dictionary in by_name.values():
			if part["name"] != &"Weapon" and randf() < 0.5:
				_stain_at(by_name, part["name"], (part["center"] as Vector2) + Vector2(randf_range(-6, 6), randf_range(-6, 6)), 2.5)


func _stain_at(by_name: Dictionary, part_name: StringName, at: Vector2, radius: float) -> void:
	var part: Dictionary = by_name[part_name]
	_blood.splat(part_name, part["image"], (part["matrix"] as Transform2D).affine_inverse() * at + part["origin"], radius)


func _open_wounds(by_name: Dictionary, hit: Vector2, direction: Vector2) -> void:
	for bone: StringName in _cut:
		var joint: Vector2 = by_name[bone]["joint"]
		var outward := (joint - (by_name[bone]["center"] as Vector2)).normalized()
		_open(bone, joint, outward, 0.9, 1.0)
		_open(BONES[bone]["on"], joint, -outward, 1.1, 0.8)

	match kind:
		Muerte.CABEZA:
			var neck: Vector2 = by_name[&"Head"]["joint"]
			_open(&"Torso", neck, (neck - (by_name[&"Torso"]["center"] as Vector2)).normalized(), 1.8, 1.6)
			_shatter_head(by_name[&"Head"], hit, direction)
			bled.emit(hit, (direction + Vector2.UP * 0.7).normalized(), 46, 2.4, 90.0, 480.0)
		Muerte.EXPLOSION:
			bled.emit(global_position, (direction + Vector2.UP).normalized(), 80, TAU, 90.0, 560.0)
		Muerte.ESCOPETA:
			bled.emit(hit, direction, 44, 1.5, 120.0, 560.0)
			bled.emit(hit, -direction, 10, 1.8, 60.0, 220.0)
		Muerte.CORTE:
			bled.emit(hit, (direction + Vector2.UP * 0.6).normalized(), 40, 1.3, 110.0, 520.0)
		Muerte.FUEGO:
			pass
		_:
			_open(&"Torso", hit, direction, 0.7, 0.6)
			bled.emit(hit, direction, 22, 1.0, 110.0, 460.0)
			bled.emit(hit, -direction, 6, 1.6, 50.0, 180.0)


func _open(bone: StringName, at: Vector2, toward: Vector2, seconds: float, power: float) -> void:
	var frame := _frame(bone)
	_wounds.append({
		"bone": bone, "at": frame.affine_inverse() * at, "toward": toward.rotated(-frame.get_rotation()),
		"left": seconds, "of": seconds, "power": power, "debt": 0.0,
	})


func _bleed(delta: float) -> void:
	for wound in _wounds:
		if wound["left"] <= 0.0:
			continue

		wound["left"] -= delta
		var fresh := clampf(wound["left"] / wound["of"], 0.0, 1.0)
		# A pulsos: un chorro parejo se lee como una canilla.
		var pulse := 0.35 + 0.65 * absf(sin(_age * 9.0))
		wound["debt"] += delta * 42.0 * float(wound["power"]) * fresh * pulse
		var amount := int(wound["debt"])
		if amount <= 0:
			continue

		wound["debt"] -= amount
		var frame := _frame(wound["bone"])
		var speed := 210.0 * float(wound["power"]) * (0.4 + 0.6 * fresh)
		bled.emit(
			frame * (wound["at"] as Vector2), (wound["toward"] as Vector2).rotated(frame.get_rotation()),
			amount, 0.7, speed * 0.5, speed
		)


# ---------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_age += delta
	_bleed(delta)

	if not _pooled and kind != Muerte.FUEGO and _age > 0.5 and _rag.speed(_points[&"Torso"][0], delta) < 24.0:
		_pooled = true
		settled.emit(torso_at())

	if _rag.resting or _age >= FREEZE_AFTER:
		return

	_rag.step(get_world_2d().direct_space_state, delta)
	for chunk in _chunks:
		# Lo que ya no se mueve tampoco gira.
		if _rag.speed(chunk["point"], delta) > 30.0:
			chunk["turn"] += float(chunk["spin"]) * delta

	_canvas.queue_redraw()
	queue_redraw()


## La carne va suelta y no en la figura: ahí adentro le tocaría el contorno del color del
## jugador, y se leería como papel picado.
func _draw() -> void:
	for chunk in _chunks:
		if chunk.has("cells"):
			var cells: Vector2 = chunk["cells"]
			var at := to_local(_rag.at[chunk["point"]]) - cells * 0.5
			draw_rect(Rect2((at / 2.0).round() * 2.0, cells), chunk["tone"])


func _draw_body() -> void:
	var here := _canvas.global_transform.affine_inverse()
	for piece in _pieces:
		_canvas.draw_set_transform_matrix(here * _frame(piece["bone"]) * (piece["offset"] as Transform2D))
		Figura.draw_piece(
			_canvas, piece["image"], piece["origin"], _tint, piece["dark"], _blood.texture(piece["name"])
		)

	for chunk in _chunks:
		if not chunk.has("image"):
			continue

		_canvas.draw_set_transform_matrix(
			here * Transform2D(chunk["turn"], _rag.at[chunk["point"]]) * (chunk["matrix"] as Transform2D)
		)
		var region: Rect2 = chunk["region"]
		var where := Rect2(-region.size * 0.5, region.size)
		_canvas.draw_texture_rect_region(Kit.piece(chunk["image"]), where, region)
		var team := Kit.piece(chunk["image"] + "_t")
		if team != null:
			_canvas.draw_texture_rect_region(team, where, region, _tint)
		# La cara de adentro, que es la que se rompió.
		_canvas.draw_rect(Rect2(-2, -2, 4, 4), FLESH[0])
