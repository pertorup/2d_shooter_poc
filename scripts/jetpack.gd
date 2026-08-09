extends RefCounted
## Reglas del jetpack: cuándo empuja, cuánto acelera y cuánto combustible gasta.
##
## Aritmética pura, sin nodos y sin red, por la misma razón que climbing.gd:
## esto corre adentro de `_rollback_tick` y tiene que dar el mismo resultado en
## el cliente y en el servidor para el mismo tick, o uno tendría al personaje
## volando y el otro cayéndose. Y así check_jetpack.gd puede probarlo de verdad.


## Si este tick el jetpack empuja.
##
## [b]Da igual estar en el piso o en el aire.[/b] Antes hacía falta distinguirlo
## porque compartía tecla con el salto y había que decidir cuál ganaba; con tecla
## propia esa pregunta desapareció, y despegar desde el piso apretando el
## acelerador es lo que uno espera de un jetpack.
##
## Se pide la señal **sostenida** de la tecla, no el flanco: anda mientras se la
## tenga apretada y se corta al soltarla.
static func can_thrust(has: bool, fuel: float, held: bool) -> bool:
	return has and fuel > 0.0 and held


## Velocidad vertical después de un tick de empuje.
##
## Arranca despacio y va ganando hasta un techo, en vez de saltar a la velocidad
## final de una: es lo que hace que despegar se sienta como un empuje y no como
## un teletransporte, y lo que deja hacer vuelos cortos y controlados tocando la
## tecla. El techo existe porque sin él el personaje se va de pantalla.
##
## `move_toward` y no una suma: acelera igual viniendo de una caída que estando
## quieto, y nunca se pasa del techo.
static func climb_velocity(velocity_y: float, delta: float, top_speed: float, accel: float) -> float:
	return move_toward(velocity_y, -top_speed, accel * delta)


## Combustible que queda después de un tick de empuje. Se mide en segundos de
## uso, que es la unidad en la que uno piensa el tanque.
static func burn(fuel: float, delta: float) -> float:
	return maxf(0.0, fuel - delta)


## Fracción del tanque, en [0, 1]. Para la barra del HUD.
static func level(fuel: float, capacity: float) -> float:
	if capacity <= 0.0:
		return 0.0

	return clampf(fuel / capacity, 0.0, 1.0)
