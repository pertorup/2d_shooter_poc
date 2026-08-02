extends SceneTree
## Verificación de la geometría del personaje. Se corre con:
##   godot --headless --script res://scripts/check_geometry.gd
##
## Comprueba que las partes cubran el cuerpo sin huecos ni desbordes y que la
## zona de headshot quede contenida y sea chica. Sin esto, un retoque de arte
## puede dejar un hueco por el que las balas no peguen en nada, o una cabeza que
## sobresalga del hitbox del cuerpo y nunca se pueda acertar.

const Parts := preload("res://scripts/body_parts.gd")

var _failures: int = 0


func _initialize() -> void:
	var half := Parts.BODY_SIZE * 0.5
	print("Cuerpo: %s (y de %.0f a %.0f)" % [Parts.BODY_SIZE, -half.y, half.y])

	var spans: Array = []
	for part in Parts.PARTS:
		var top: float = part["offset"].y - part["size"].y * 0.5
		var bottom: float = part["offset"].y + part["size"].y * 0.5
		spans.append({"name": part["name"], "top": top, "bottom": bottom})
		print("  %-6s y %6.1f .. %6.1f   ancho %.0f" % [part["name"], top, bottom, part["size"].x])

		_check(part["size"].x <= Parts.BODY_SIZE.x, "%s no sobresale de ancho" % part["name"])
		_check(top >= -half.y - 0.01 and bottom <= half.y + 0.01, "%s entra en el cuerpo" % part["name"])

	spans.sort_custom(func(a, b): return a["top"] < b["top"])
	_check(is_equal_approx(spans[0]["top"], -half.y), "la primera parte arranca en el borde de arriba")
	_check(is_equal_approx(spans[-1]["bottom"], half.y), "la ultima parte termina en el borde de abajo")

	for i in range(spans.size() - 1):
		_check(
			is_equal_approx(spans[i]["bottom"], spans[i + 1]["top"]),
			"%s y %s se tocan sin hueco" % [spans[i]["name"], spans[i + 1]["name"]]
		)

	var head_top: float = Parts.HEAD_OFFSET.y - Parts.HEAD_SIZE.y * 0.5
	var head_bottom: float = Parts.HEAD_OFFSET.y + Parts.HEAD_SIZE.y * 0.5
	_check(head_top >= -half.y and head_bottom <= half.y, "la cabeza esta dentro del hitbox del cuerpo")
	_check(Parts.HEAD_SIZE.x < Parts.BODY_SIZE.x, "la cabeza es mas angosta que el cuerpo")

	var head_area: float = Parts.HEAD_SIZE.x * Parts.HEAD_SIZE.y
	var body_area: float = Parts.BODY_SIZE.x * Parts.BODY_SIZE.y
	var ratio := 100.0 * head_area / body_area
	print("Zona de headshot: %.0f px2 sobre %.0f  (%.1f%% de la silueta)" % [head_area, body_area, ratio])
	_check(ratio < 20.0, "acertar la cabeza es dificil (menos del 20%)")

	print("")
	if _failures == 0:
		print("OK: geometria consistente")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)

	quit(1 if _failures > 0 else 0)


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
