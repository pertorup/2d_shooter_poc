extends RefCounted

## Versión del protocolo de juego.
##
## Subila cuando quieras marcar un hito. Para detectar builds distintos **no
## hace falta** subirla: eso lo resuelve la huella de abajo.
const CURRENT: String = "0.11.0"

## Huella del build, que deploy.ps1 reescribe en cada exportación.
##
## Existe porque en alfa no se sube el número de versión en cada cambio, y sin
## algo que cambie solo, un cliente viejo pasa el control de versión y después
## falla de formas imposibles de diagnosticar. Pasó: un build de un día antes
## quedó colgado en "Conectando..." porque Godot bloqueó todos sus RPC por
## checksum, sin un solo mensaje que lo explicara.
const Build := preload("res://scripts/build_id.gd")


static func build_id() -> String:
	return Build.ID


## Lo que se compara en el handshake: versión más build.
static func full() -> String:
	return "%s+%s" % [CURRENT, build_id()]
