extends RefCounted
## Las dos curaciones: cuánto curan, cuánto tardan y cuántas se llevan encima.
##
## Quién se está curando lo decide `Player._resolve_heal`, adentro de la simulación.

const NONE: int = 0
const SYRINGE: int = 1
const MEDKIT: int = 2

const KINDS: Array[int] = [SYRINGE, MEDKIT]

## Qué acción aplica cada una. Ver [Controls].
const ACTIONS: Dictionary = {SYRINGE: "syringe", MEDKIT: "medkit"}
const NAMES: Dictionary = {SYRINGE: "INYECCIÓN", MEDKIT: "BOTIQUÍN"}
const COLORS: Dictionary = {SYRINGE: Color("#6cf08a"), MEDKIT: Color("#ff6a5e")}

const MAX_SYRINGES: int = 2
const MAX_MEDKITS: int = 1

## Lo que se ve en la mano mientras se la aplica, con las mismas claves que un arma.
const PROPS: Dictionary = {
	SYRINGE: {"id": "jeringa", "sprite_size": Vector2(20, 5), "sprite_color": Color("#6cf08a")},
	MEDKIT: {"id": "botiquin", "sprite_size": Vector2(18, 14), "sprite_color": Color("#f2f2ee")},
}


static func limit(kind: int) -> int:
	return MAX_MEDKITS if kind == MEDKIT else MAX_SYRINGES


static func ticks(kind: int) -> int:
	var seconds: float = Tuning.medkit_seconds if kind == MEDKIT else Tuning.syringe_seconds
	return maxi(1, NetworkTime.seconds_to_ticks(seconds))


## Con cuánta vida se queda alguien que tenía [param health].
static func healed(kind: int, health: int) -> int:
	var full := roundi(Tuning.max_health)
	return full if kind == MEDKIT else mini(full, health + roundi(Tuning.syringe_heal))
