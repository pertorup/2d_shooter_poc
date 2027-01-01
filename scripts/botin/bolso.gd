extends RefCounted
## Las armas que lleva alguien además de la pistola, y en qué lugar está cada una.
##
## Es aritmética sobre un entero, seis bits por lugar con el índice del arma más uno: así
## viaja como una sola propiedad. El orden importa porque es la tecla, y un lugar que se
## vacía queda vacío: que la 3 pase a ser la 2 sola confunde a la mano.

const BITS: int = 6
const MASK: int = 63

## Cuántos entran en el entero. El límite de juego es `Tuning.weapon_slots`.
const PLACES: int = 10

const NONE: int = -1


## Qué arma hay en [param place], contando desde 0.
static func at(bag: int, place: int) -> int:
	return ((bag >> (place * BITS)) & MASK) - 1 if place >= 0 and place < PLACES else NONE


static func put(bag: int, place: int, weapon: int) -> int:
	var shift := place * BITS
	return (bag & ~(MASK << shift)) | ((weapon + 1) << shift)


static func find(bag: int, weapon: int) -> int:
	for place in PLACES:
		if weapon >= 0 and at(bag, place) == weapon:
			return place

	return NONE


## El primer lugar vacío de los primeros [param limit].
static func free_place(bag: int, limit: int) -> int:
	for place in mini(limit, PLACES):
		if at(bag, place) == NONE:
			return place

	return NONE


static func weapons(bag: int) -> Array[int]:
	var found: Array[int] = []
	for place in PLACES:
		if at(bag, place) != NONE:
			found.append(at(bag, place))

	return found


## La que sigue a [param current] ([param step] 1) o la anterior (-1), dando la vuelta.
## [param sidearm] es la que va siempre, y cuenta como la primera.
static func cycle(bag: int, sidearm: int, current: int, step: int) -> int:
	var all: Array[int] = [sidearm]
	all.append_array(weapons(bag))
	return all[posmod(maxi(0, all.find(current)) + step, all.size())]


## A cuál lleva la tecla [param key]: la 1 es la de siempre, las demás son los lugares.
static func for_key(bag: int, sidearm: int, key: int) -> int:
	return sidearm if key == 1 else at(bag, key - 2)
