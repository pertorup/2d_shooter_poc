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
## `sprite_size` y `sprite_color` son andamiaje hasta tener el spritesheet.
## Cuando llegue, se cambian por `texture` y `region` y no hay que tocar nada
## más: el arma ya es un objeto reemplazable.

const Config := preload("res://scripts/game_config.gd")

## Catálogo en uso. Arranca con estos valores y lo pisa el archivo de
## configuración al arrancar; en una partida, lo pisa lo que manda el servidor.
var catalog: Array[Dictionary] = DEFAULTS.duplicate(true)

## Si el archivo no está o está roto, el juego arranca igual con esto.
const DEFAULTS: Array[Dictionary] = [
	{
		"id": "pistola",
		"name": "Pistola",
		"damage": 20,
		"cooldown_ticks": 12,
		"bullet_speed": 900.0,
		"bullet_range": 900.0,
		"muzzle_offset": 34.0,
		"sprite_size": Vector2(16, 5),
		"sprite_color": Color(0.85, 0.85, 0.9),
	},
	{
		"id": "rifle",
		"name": "Rifle",
		"damage": 12,
		"cooldown_ticks": 5,
		"bullet_speed": 1500.0,
		"bullet_range": 1400.0,
		"muzzle_offset": 42.0,
		"sprite_size": Vector2(28, 4),
		"sprite_color": Color(0.6, 0.72, 0.55),
	},
	{
		"id": "escopeta",
		"name": "Escopeta",
		"damage": 45,
		"cooldown_ticks": 34,
		"bullet_speed": 750.0,
		"bullet_range": 420.0,
		"muzzle_offset": 38.0,
		"sprite_size": Vector2(22, 7),
		"sprite_color": Color(0.78, 0.55, 0.38),
	},
]


func _ready() -> void:
	load_from_file()


func get_def(index: int) -> Dictionary:
	return catalog[clampi(index, 0, catalog.size() - 1)]


func count() -> int:
	return catalog.size()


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
	var loaded: Array[Dictionary] = []
	for entry in entries:
		if typeof(entry) != TYPE_DICTIONARY:
			continue

		var def := _normalize(entry)
		if not def.is_empty():
			loaded.append(def)

	if loaded.is_empty():
		push_warning("El catálogo de armas quedó vacío, se mantiene el anterior")
		return

	catalog = loaded


## Los tipos que JSON no sabe expresar se arman acá: el tamaño viene como [w, h]
## y el color como "#rrggbb".
func _normalize(entry: Dictionary) -> Dictionary:
	var fallback: Dictionary = DEFAULTS[0]
	var def := {
		"id": entry.get("id", "arma"),
		"name": entry.get("name", entry.get("id", "Arma")),
		"damage": int(entry.get("damage", fallback["damage"])),
		"cooldown_ticks": int(entry.get("cooldown_ticks", fallback["cooldown_ticks"])),
		"bullet_speed": float(entry.get("bullet_speed", fallback["bullet_speed"])),
		"bullet_range": float(entry.get("bullet_range", fallback["bullet_range"])),
		"muzzle_offset": float(entry.get("muzzle_offset", fallback["muzzle_offset"])),
		"sprite_size": fallback["sprite_size"],
		"sprite_color": fallback["sprite_color"],
	}

	var size: Variant = entry.get("sprite_size")
	if typeof(size) == TYPE_ARRAY and size.size() >= 2:
		def["sprite_size"] = Vector2(float(size[0]), float(size[1]))

	var color: Variant = entry.get("sprite_color")
	if typeof(color) == TYPE_STRING and Color.html_is_valid(color):
		def["sprite_color"] = Color.html(color)

	return def


## Si el catálogo en uso se apartó del de fábrica. Sirve para que un cliente que
## no tocó las armas no se las pise al resto al entrar.
func differs_from_defaults() -> bool:
	if catalog.size() != DEFAULTS.size():
		return true

	for i in catalog.size():
		for key in catalog[i]:
			if not DEFAULTS[i].has(key) or catalog[i][key] != DEFAULTS[i][key]:
				return true

	return false


## Para mandarlo por red: los Vector2 y Color viajan bien, pero se serializa a
## la misma forma del archivo para que sea un solo formato en todo el sistema.
func to_data() -> Array:
	var out: Array = []
	for def in catalog:
		out.append({
			"id": def["id"],
			"name": def["name"],
			"damage": def["damage"],
			"cooldown_ticks": def["cooldown_ticks"],
			"bullet_speed": def["bullet_speed"],
			"bullet_range": def["bullet_range"],
			"muzzle_offset": def["muzzle_offset"],
			"sprite_size": [def["sprite_size"].x, def["sprite_size"].y],
			"sprite_color": "#" + def["sprite_color"].to_html(false),
		})

	return out
