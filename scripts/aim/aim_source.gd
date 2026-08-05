class_name AimSource
extends RefCounted
## De dónde sale el pedido de apuntado.
##
## Devuelve un vector crudo, sin normalizar y sin cuantizar: la única
## responsabilidad de un origen es leer un dispositivo. Quién lo convierte en
## una de las ocho direcciones es [AimComponent], y por eso cambiar el
## dispositivo no puede cambiar el comportamiento del apuntado.
##
## Un vector cero significa "no estoy pidiendo apuntar", no "apuntar al centro".


## Vector deseado en este instante. Se llama una vez por tick de red, nunca
## desde la simulación.
func read() -> Vector2:
	return Vector2.ZERO
