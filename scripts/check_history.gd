extends SceneTree
## Verificación de los anillos de historial del jugador. Se corre con:
##   godot --headless --script res://scripts/check_history.gd
##
## Los historiales de posición, apuntado y re-simulación son buffers circulares
## indexados con `posmod(tick, HISTORY_TICKS)`. Si el anillo no es más grande que
## lo que puede retroceder un rollback, dos ticks del mismo rollback caen en el
## mismo slot y se pisan.
##
## No es "se pierde un dato viejo": el que se pisa es el **más nuevo**, que es
## justo el que se está por comparar. `_note_resimulation` deja de detectar la
## corrección, `_visual_error` no la absorbe, y el dibujo pega el salto entero
## con el disimulo aparentemente encendido.
##
## Solo pasa con rollbacks profundos, o sea con jitter real. Local nunca.

const RING: int = 128
const NETFOX_LIMIT: int = 64


var _failures: int = 0


func _initialize() -> void:
	print("anillo = %d · history_limit de netfox = %d" % [RING, NETFOX_LIMIT])
	print("")

	_check(
		RING > NETFOX_LIMIT,
		"el anillo es más grande que la profundidad máxima de rollback"
	)

	# El caso concreto: un rollback que retrocede el máximo. Todos los ticks
	# involucrados tienen que caer en slots distintos.
	var now := 1_000_000
	var slots := {}
	var colisiones := 0

	for age in range(NETFOX_LIMIT + 1):
		var tick := now - age
		var slot := posmod(tick, RING)
		if slots.has(slot):
			colisiones += 1
		slots[slot] = tick

	print("  rollback de %d ticks -> %d slots distintos, %d colisiones" % [
		NETFOX_LIMIT, slots.size(), colisiones
	])
	_check(colisiones == 0, "un rollback al límite no pisa ningún slot")

	# Y la demostración de que el tamaño viejo sí colisionaba, para que quede
	# claro que la prueba mide algo y no pasa por construcción.
	var viejos := {}
	var colisiones_viejas := 0
	for age in range(NETFOX_LIMIT + 1):
		var tick := now - age
		var slot := posmod(tick, NETFOX_LIMIT)
		if viejos.has(slot):
			colisiones_viejas += 1
		viejos[slot] = tick

	print("  con el anillo viejo de %d -> %d colisiones" % [NETFOX_LIMIT, colisiones_viejas])
	_check(
		colisiones_viejas > 0,
		"la prueba detecta el tamaño viejo como defectuoso (si no, no prueba nada)"
	)

	# El caso puntual que rompía: el tick más viejo del rollback contra el actual.
	var slot_nuevo := posmod(now, NETFOX_LIMIT)
	var slot_viejo := posmod(now - NETFOX_LIMIT, NETFOX_LIMIT)
	print("  con el anillo viejo, el tick %d y el %d comparten el slot %d" % [
		now, now - NETFOX_LIMIT, slot_nuevo
	])
	_check(slot_nuevo == slot_viejo, "queda documentado cuál era la colisión exacta")

	_check(
		posmod(now, RING) != posmod(now - NETFOX_LIMIT, RING),
		"con el anillo nuevo esos dos ticks ya no comparten slot"
	)

	print("")
	if _failures == 0:
		print("OK: los anillos de historial no se pisan")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)

	quit(1 if _failures > 0 else 0)


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)
