extends RefCounted
## Los tipos de granada. Todos vuelan, se apuntan y viajan por red igual; cambia qué hace
## cada uno al llegar, y eso está en `GranadaWorld._explode`.
##
## Las que lleva alguien van juntas en un entero, cuatro bits por tipo: así agregar uno no
## suma otra propiedad que replicar. El tope es del total. Ver `Player.grenade_bag`.

const FRAG: int = 0
const MOLOTOV: int = 1

const ALL: Array[Dictionary] = [
	{
		"name": "GRANADA", "plural": "GRANADAS", "color": Color("#b9d36a"),
		"art": "granada", "icon": ["w_granada", Rect2(17, 4, 14, 20)],
	},
	{
		"name": "MOLOTOV", "plural": "MOLOTOVS", "color": Color("#ff9a3c"),
		"art": "molotov", "icon": ["w_molotov", Rect2(17, 1, 14, 26)],
	},
]

const BITS: int = 4
const MASK: int = 15


static func count(bag: int, kind: int) -> int:
	return (bag >> (kind * BITS)) & MASK


static func total(bag: int) -> int:
	var sum := 0
	for kind in ALL.size():
		sum += count(bag, kind)
	return sum


static func add(bag: int, kind: int, amount: int) -> int:
	return bag + (clampi(count(bag, kind) + amount, 0, MASK) - count(bag, kind) << (kind * BITS))


static func text(kind: int, amount: int) -> String:
	return "+%d %s" % [amount, ALL[kind]["name" if amount == 1 else "plural"]]
