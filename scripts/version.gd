extends RefCounted

## Versión del protocolo de juego.
##
## Subila en cada build que cambie la simulación, la red o las escenas
## replicadas. El servidor rechaza a cualquier cliente que no coincida exacto:
## es preferible un "actualizá el cliente" claro a una desincronización
## silenciosa, que es imposible de diagnosticar desde adentro de la partida.
const CURRENT: String = "0.4.2"
