extends RefCounted
## De qué murió alguien. Lo decide el servidor, que es el que sabe qué le pegó, y viaja
## como un entero: cada máquina arma con eso su propio cadáver.

enum { BALA, ESCOPETA, CABEZA, EXPLOSION, CORTE, FUEGO }


## La explosión gana sobre el tiro en la cabeza: un cohete en la cara no deja una cabeza
## que reventar por separado.
static func kind(headshot: bool, blasted: bool, pellets: int) -> int:
	if blasted:
		return EXPLOSION
	if headshot:
		return CABEZA
	return ESCOPETA if pellets > 1 else BALA
