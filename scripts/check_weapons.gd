extends SceneTree
## Verificación del sistema de armas. Se corre con:
##   godot --headless --script res://scripts/check_weapons.gd
##
## Cubre lo que se puede probar sin red y sin pantalla, que resulta ser casi
## todo lo que importa: el cargador, la recarga, la cadencia, el retroceso y el
## daño de área son aritmética sobre ticks enteros, y están en archivos aparte
## justamente para poder ejercitarlos acá en vez de tener que levantar dos
## instancias y mirar.
##
## Lo que **no** cubre, y hay que probar a mano contra un servidor: que el
## servidor rechace un disparo sin munición y que el cambio de arma viaje bien.

const WeaponState := preload("res://scripts/weapon_state.gd")
const Recoil := preload("res://scripts/weapon_recoil.gd")
const Bloom := preload("res://scripts/weapon_bloom.gd")
const Blast := preload("res://scripts/blast.gd")
const Catalog := preload("res://scripts/weapons.gd")

var _failures: int = 0


func _process(_delta: float) -> bool:
	_check_catalog()
	_check_cadence()
	_check_magazine()
	_check_reload()
	_check_shell_reload()
	_check_tactical_reload()
	_check_weapon_switch()
	_check_recoil()
	_check_bloom()
	_check_determinism()
	_check_blast()
	_check_shake()
	_check_lifetime()

	print("")
	if _failures == 0:
		print("OK: el sistema de armas se comporta como está especificado")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)

	quit(1 if _failures > 0 else 0)
	return true


# ---------------------------------------------------------------------------

## El catálogo de fábrica tiene que traer las armas en orden —el índice viaja por la
## red—, y todas tienen que tener todos los campos: un campo faltante se
## manifiesta como un error de índice recién al disparar.
func _check_catalog() -> void:
	print("Catálogo:")

	var weapons := Catalog.new()
	var expected := [
		"pistola", "smg", "escopeta", "rifle", "rocket",
		"hacha", "motosierra", "cuchilla", "katana",
		"lanzallamas",
	]

	_check(weapons.count() == expected.size(),
		"el catálogo trae %d armas" % expected.size())

	for i in expected.size():
		var def := weapons.get_def(i)
		_check(def["id"] == expected[i],
			"el arma %d es %s" % [i, expected[i]])

		for field in Catalog.FIELDS:
			if not def.has(field):
				_check(false, "%s declara %s" % [def["id"], field])

	# Las cadencias pedidas, en RPM. A 60 Hz, RPM = 3600 / cooldown_ticks.
	var rpm := {"pistola": 300, "smg": 900, "escopeta": 70, "rifle": 500, "rocket": 40}
	for i in rpm.size():
		var def := weapons.get_def(i)
		var actual := 3600.0 / float(def["cooldown_ticks"])
		var wanted: float = rpm[def["id"]]
		print("    %-16s %4.0f RPM (pedido %d) · cargador %d · recarga %.2f s%s" % [
			def["id"], actual, wanted, int(def["magazine_size"]),
			float(def["reload_ticks"]) / 60.0,
			" por bala" if def["reload_per_shell"] else "",
		])
		# 10% de margen: la cadencia se redondea a ticks enteros y no siempre da
		# el RPM exacto. Lo que importa es que ninguna quede en otro orden de
		# magnitud por un cero de más en el archivo.
		_check(absf(actual - wanted) / wanted < 0.1,
			"la cadencia de %s cae dentro del 10%% de lo pedido" % def["id"])

	weapons.free()


## Recargar con bala en recámara tiene que tardar menos que recargar en seco.
##
## Es la única parte de la recarga que es una decisión y no un trámite, así que lo
## que hay que verificar no es solo que los números sean distintos: es que la
## recarga en seco siga tardando **exactamente** lo que tardaba antes de que esto
## existiera. Si al agregar la variante táctica se hubiera acelerado también la de
## en seco, el catálogo entero quedaría rebalanceado en silencio.
func _check_tactical_reload() -> void:
	print("Recarga táctica:")

	var weapons := Catalog.new()
	var state := WeaponState.new()
	state.configure(weapons.count(), weapons.magazine_sizes())

	for i in weapons.count():
		var def := weapons.get_def(i)
		var dry := WeaponState.stage_ticks(def, true)
		var loaded := WeaponState.stage_ticks(def, false)

		_check_silent(dry == maxi(1, int(def["reload_ticks"])),
			"%s en seco tarda lo que dice reload_ticks" % def["id"])
		_check_silent(loaded <= dry,
			"%s cargado no puede tardar más que en seco" % def["id"])

		var tactical := int(def["reload_ticks_tactical"])
		if def["reload_per_shell"] or tactical <= 0:
			# Sin distinción: la escopeta carga de a una y el cohete tiene cargador
			# de una sola bala, así que toda recarga suya es en seco.
			_check_silent(loaded == dry,
				"%s no distingue y tarda siempre lo mismo" % def["id"])
			print("    %-16s %5.2f s, sin distinción" % [def["id"], dry / 60.0])
			continue

		_check_silent(loaded == tactical,
			"%s cargado tarda lo que dice reload_ticks_tactical" % def["id"])
		print("    %-16s %5.2f s en seco · %5.2f s cargado (%.0f%% menos)" % [
			def["id"], dry / 60.0, loaded / 60.0,
			100.0 * (1.0 - float(loaded) / float(dry)),
		])

	_check(true, "las duraciones del catálogo son consistentes")

	# Y lo que importa de verdad: que la recarga termine en el tick que le toca.
	var rifle := weapons.get_def(3)
	var dry := WeaponState.stage_ticks(rifle, true)
	var loaded := WeaponState.stage_ticks(rifle, false)

	state.select(3, 0)
	state.set_ammo(5)
	state.request_reload(100, rifle)
	_check(state.reload_ends == 100 + loaded,
		"con 5 balas el rifle recarga en %d ticks y no en %d" % [loaded, dry])
	state.advance(100 + loaded, rifle)
	_check(state.ammo() == int(rifle["magazine_size"]),
		"la recarga táctica llena el cargador igual")

	state.set_ammo(0)
	state.request_reload(500, rifle)
	_check(state.reload_ends == 500 + dry,
		"en seco el rifle vuelve a tardar los %d ticks de siempre" % dry)

	# La barra de progreso tiene que medir contra la etapa que está corriendo. Con
	# la táctica midiendo contra la de en seco, arrancaba por la mitad.
	state.set_ammo(5)
	state.state = WeaponState.IDLE
	state.request_reload(1000, rifle)
	_check(is_zero_approx(state.reload_progress(1000, rifle)),
		"la recarga táctica arranca en 0 y no por la mitad")
	_check(is_equal_approx(state.reload_progress(1000 + loaded, rifle), 1.0),
		"y llega a 1 justo cuando termina")

	weapons.free()


## Cada arma con su propia cadencia y su propio contador. Cambiar de arma y
## volver no puede saltearse el enfriamiento del lanzacohetes.
func _check_cadence() -> void:
	print("Cadencia:")

	var weapons := Catalog.new()
	var state := WeaponState.new()
	state.configure(weapons.count(), weapons.magazine_sizes())

	var pistol := weapons.get_def(0)
	var rocket := weapons.get_def(4)

	_check(state.can_fire(0, pistol), "el primer disparo sale sin esperar")
	state.note_fire(0, pistol)
	_check(not state.can_fire(5, pistol), "a los 5 ticks la pistola todavía no puede")
	_check(state.can_fire(12, pistol), "a los 12 ticks (300 RPM) ya puede")

	# El caso del contador compartido: disparar el cohete, escaparse a la pistola
	# y volver no puede devolver el cohete listo.
	state.select(4, 100)
	state.note_fire(100, rocket)
	state.select(0, 110)
	state.select(4, 120)
	# El cohete tiene cargador de 1, así que después de disparar está vacío: para
	# aislar la cadencia de la munición hay que reponerla a mano. Que en el juego
	# real las dos cosas se sumen es justamente lo que lo hace lento.
	state.set_ammo(1)
	_check(not state.can_fire(120, rocket),
		"cambiar de arma y volver no saltea el enfriamiento del cohete")
	_check(state.can_fire(190, rocket), "el cohete vuelve a los 90 ticks (40 RPM)")

	weapons.free()


## El cargador se vacía y sin recargar no se dispara más.
func _check_magazine() -> void:
	print("Cargador:")

	var weapons := Catalog.new()
	var state := WeaponState.new()
	state.configure(weapons.count(), weapons.magazine_sizes())

	var pistol := weapons.get_def(0)
	var size := int(pistol["magazine_size"])
	_check(state.ammo() == size, "arranca con el cargador lleno (%d)" % size)

	var tick := 0
	var shots := 0
	while shots < size:
		_check_silent(state.can_fire(tick, pistol), "bala %d disponible" % (shots + 1))
		state.note_fire(tick, pistol)
		shots += 1
		tick += int(pistol["cooldown_ticks"])

	_check(state.ammo() == 0, "después de %d tiros el cargador está en 0" % size)
	_check(not state.can_fire(tick, pistol), "en seco no se puede disparar")


	weapons.free()


## La recarga tarda lo que dice el arma, y durante ese rato no se dispara.
func _check_reload() -> void:
	print("Recarga completa:")

	var weapons := Catalog.new()
	var state := WeaponState.new()
	state.configure(weapons.count(), weapons.magazine_sizes())

	var rifle := weapons.get_def(3)
	state.select(3, 0)
	state.set_ammo(3)

	_check(state.request_reload(100, rifle), "R con el cargador a medias arranca la recarga")
	_check(not state.request_reload(101, rifle), "R durante la recarga no reinicia el temporizador")

	# La duración se le pregunta al estado en vez de leerla del catálogo: con tres
	# balas adentro esta es una recarga **táctica**, o sea más corta que
	# `reload_ticks` (ver WeaponState.stage_ticks). Antes de que existiera esa
	# distinción las dos eran lo mismo y acá había un número fijo; dejarlo así hacía
	# que este chequeo midiera 22 ticks después de que la recarga ya había
	# terminado. Lo que se prueba es la regla —el cargador no sube hasta el final y
	# no se puede disparar mientras dura—, y esa regla no depende de cuánto dure.
	var ticks := WeaponState.stage_ticks(rifle, false)
	state.advance(100 + ticks - 1, rifle)
	_check(state.state == WeaponState.RELOADING, "un tick antes sigue recargando")
	_check(not state.can_fire(100 + ticks - 1, rifle), "recargando no se puede disparar")
	_check(state.ammo() == 3, "recargando el cargador todavía no subió")

	state.advance(100 + ticks, rifle)
	_check(state.state != WeaponState.RELOADING,
		"a los %d ticks (%.2f s) terminó" % [ticks, float(ticks) / 60.0])
	_check(state.ammo() == int(rifle["magazine_size"]), "el cargador quedó lleno")

	_check(not state.request_reload(500, rifle), "R con el cargador lleno no hace nada")

	# Un cliente que se cuelga medio segundo tiene que ponerse al día de una,
	# no quedarse a medio recargar para siempre. Esta arranca en seco, así que dura
	# lo otro: se pide de nuevo en vez de reusar el número de arriba.
	state.set_ammo(0)
	state.request_reload(1000, rifle)
	state.advance(1000 + WeaponState.stage_ticks(rifle, true) * 3, rifle)
	_check(state.ammo() == int(rifle["magazine_size"]),
		"un salto grande de ticks no deja la recarga colgada")

	weapons.free()


## La escopeta carga bala por bala, y cortar a la mitad conserva lo cargado.
func _check_shell_reload() -> void:
	print("Recarga bala por bala (escopeta):")

	var weapons := Catalog.new()
	var state := WeaponState.new()
	state.configure(weapons.count(), weapons.magazine_sizes())

	var shotgun := weapons.get_def(2)
	var step := int(shotgun["reload_ticks"])
	var size := int(shotgun["magazine_size"])
	state.select(2, 0)
	state.set_ammo(size - 1)

	_check(shotgun["reload_per_shell"], "la escopeta está marcada como recarga por bala")

	state.request_reload(0, shotgun)
	state.advance(step, shotgun)
	_check(state.ammo() == size, "una bala entra a los %d ticks" % step)
	_check(state.state != WeaponState.RELOADING, "con el cargador lleno la recarga termina sola")

	# Vacía del todo: tiene que meter las seis, una por una.
	state.set_ammo(0)
	state.request_reload(1000, shotgun)
	for shell in range(1, size + 1):
		state.advance(1000 + step * shell, shotgun)
		_check_silent(state.ammo() == shell, "bala %d cargada" % shell)

	_check(state.ammo() == size,
		"el cargador entero tarda %d balas x %d ticks = %.2f s" % [
			size, step, float(size * step) / 60.0
		])
	_check(state.state != WeaponState.RELOADING, "al llenarse deja de recargar")

	# [b]Lo pedido: disparar en el medio de la recarga.[/b] Con una bala adentro ya
	# se puede tirar, y el tiro corta la recarga en ese instante.
	state.set_ammo(0)
	state.request_reload(3000, shotgun)
	_check(not state.can_fire(3000, shotgun), "en seco y recargando todavía no puede disparar")

	state.advance(3000 + step, shotgun)
	_check(state.ammo() == 1, "entra la primera bala")
	_check(state.can_fire(3000 + step, shotgun),
		"con una bala en la recámara ya puede disparar sin esperar el resto")

	state.note_fire(3000 + step, shotgun)
	_check(state.state != WeaponState.RELOADING, "y disparar corta la recarga")
	_check(state.ammo() == 0, "gastando la bala que había entrado")

	# Que la recarga completa siga siendo atómica: ahí el cargador está afuera.
	var rifle := weapons.get_def(3)
	state.select(3, 4000)
	state.set_ammo(5)
	state.request_reload(4000, rifle)
	_check(not state.can_fire(4000, rifle),
		"con recarga completa NO se puede disparar aunque queden balas")
	state.select(2, 4100)

	# Cortar a la mitad: lo que ya entró se queda.
	state.set_ammo(0)
	state.request_reload(2000, shotgun)
	state.advance(2000 + step * 2, shotgun)
	_check(state.ammo() == 2, "a mitad de recarga hay 2 balas cargadas")
	state.select(0, 2000 + step * 2)
	state.select(2, 3000)
	_check(state.ammo() == 2, "cambiar de arma y volver conserva las 2 que ya habían entrado")

	weapons.free()


## Cambiar de arma cancela la recarga, y cada arma conserva su propio cargador.
func _check_weapon_switch() -> void:
	print("Cambio de arma:")

	var weapons := Catalog.new()
	var state := WeaponState.new()
	state.configure(weapons.count(), weapons.magazine_sizes())

	var pistol := weapons.get_def(0)
	var smg := weapons.get_def(1)

	state.note_fire(0, pistol)
	state.note_fire(12, pistol)
	_check(state.ammo() == int(pistol["magazine_size"]) - 2, "la pistola gastó 2")

	state.select(1, 20)
	_check(state.ammo() == int(smg["magazine_size"]),
		"la SMG viene con su propio cargador lleno")

	# Gastar una bala primero: con el cargador lleno el pedido de recarga se
	# ignora, que es exactamente lo que comprueba _check_reload.
	state.note_fire(25, smg)
	state.request_reload(30, smg)
	_check(state.state == WeaponState.RELOADING, "la SMG arrancó a recargar")
	state.select(0, 35)
	_check(state.state != WeaponState.RELOADING, "cambiar de arma cancela la recarga")
	_check(state.ammo() == int(pistol["magazine_size"]) - 2,
		"volver a la pistola la encuentra como se la dejó")

	weapons.free()


## El retroceso se acumula, tiene techo y se recupera solo.
func _check_recoil() -> void:
	print("Retroceso:")

	var weapons := Catalog.new()
	var smg := weapons.get_def(1)
	var pistol := weapons.get_def(0)

	var recoil := Recoil.new()
	var first := recoil.punch(0, smg)
	_check(is_equal_approx(first, float(smg["recoil_kick"])),
		"un tiro suelto ya sale con la patada del arma (%.1f°)" % first)

	# Ráfaga sostenida a la cadencia del arma.
	var step := int(smg["cooldown_ticks"])
	var last := 0.0
	for shot in range(1, 20):
		last = recoil.punch(step * shot, smg)

	_check(last > first * 3.0, "una ráfaga de SMG acumula retroceso (%.1f°)" % last)
	_check(last <= float(smg["recoil_max"]) + 0.001,
		"y no pasa el techo de %.0f°" % float(smg["recoil_max"]))

	# Soltar el gatillo lo devuelve a cero.
	var settled := recoil.amount_at(step * 20 + 600, smg)
	_check(is_zero_approx(settled), "soltando el gatillo vuelve a cero")

	# La pistola tiene que patear mucho menos que la SMG con la misma cantidad
	# de tiros: es lo que distingue un arma de precisión de una de rociar.
	var pistol_recoil := Recoil.new()
	for shot in range(0, 20):
		pistol_recoil.punch(int(pistol["cooldown_ticks"]) * shot, pistol)

	var pistol_max := pistol_recoil.amount_at(int(pistol["cooldown_ticks"]) * 19, pistol)
	print("    tras 20 tiros: pistola %.1f° · SMG %.1f°" % [pistol_max, last])
	_check(pistol_max < last, "la pistola patea menos que la SMG")

	# Lo que se arma en `_spawn()` y lo que se acumula en `_after_fire()` tienen
	# que ser el mismo número: si se separan, el cliente dibuja la bala con un
	# ángulo y el servidor la resuelve con otro, que es el bug de la bala que
	# dobla en el aire.
	var paired := Recoil.new()
	paired.punch(0, smg)
	_check(is_equal_approx(paired.next(40, smg), paired.punch(40, smg)),
		"next() y punch() dan el mismo desvío para el mismo tick")

	# [b]Invariante de diseño.[/b] Si la recuperación le gana a la patada entre
	# dos disparos, el arma dispara siempre con el mismo desvío y no hay nada que
	# administrar. Es un cero silencioso: el retroceso "anda" y simplemente no
	# crece nunca. Ya pasó una vez con estos mismos números.
	for i in weapons.count():
		var def := weapons.get_def(i)
		if int(def["magazine_size"]) <= 1:
			# Un arma de un solo tiro recarga entre disparo y disparo: nunca
			# encadena, así que no tiene con qué acumular.
			continue
		if float(def["flame_radius"]) > 0.0:
			# Un chorro no patea: lo que se administra es el alcance.
			_check(float(def["recoil_kick"]) == 0.0, "%s no tiene retroceso" % def["id"])
			continue

		var net: float = float(def["recoil_kick"]) - float(def["recoil_recovery"]) * float(int(def["cooldown_ticks"]))
		_check(net > 0.0, "el retroceso de %s crece sosteniendo el gatillo (+%.2f°/tiro)" % [
			def["id"], net,
		])

	weapons.free()


## El bloom: primer disparo limpio, apertura acotada, balas libres de la ráfaga,
## corte por pausa, castigo por moverse y recuperación exponencial.
func _check_bloom() -> void:
	print("Bloom:")

	var dt := 1.0 / 60.0
	var weapons := Catalog.new()
	var pistol := weapons.get_def(0)
	var smg := weapons.get_def(1)
	var rocket := weapons.get_def(4)

	# --- Primer disparo ----------------------------------------------------
	var bloom := Bloom.new()
	_check(is_zero_approx(bloom.next(0, pistol, dt, 0.0)),
		"quieto, el primer disparo sale sin bloom")
	_check(is_equal_approx(bloom.next(0, pistol, dt, 1.0), float(pistol["bloom_move"])),
		"corriendo, el primer disparo ya paga %.1f° de entrada" % float(pistol["bloom_move"]))

	# --- Spam de clicks ----------------------------------------------------
	var step := int(pistol["cooldown_ticks"])
	var opened := 0.0
	for shot in 8:
		opened = bloom.punch(step * shot, pistol, dt, 0.0)

	_check(opened > 0.0, "spamear la pistola a su cadencia abre el cono (%.2f°)" % opened)
	_check(opened <= float(pistol["bloom_max"]) + 0.001,
		"y no pasa el techo de %.1f°" % float(pistol["bloom_max"]))

	# Lo que se lee en `_spawn()` y lo que se acumula en `_after_fire()` tienen que
	# ser el mismo número, igual que con el retroceso: si se separan, el cliente
	# dibuja la bala con un ángulo y el servidor la resuelve con otro.
	var paired := Bloom.new()
	paired.punch(0, smg, dt, 0.0)
	_check(is_equal_approx(paired.next(40, smg, dt, 0.5), paired.punch(40, smg, dt, 0.5)),
		"next() y punch() dan el mismo cono para el mismo tick")

	# --- Balas libres de la ráfaga (SMG) -----------------------------------
	var free := int(smg["bloom_free_shots"])
	var burst := Bloom.new()
	var interval := int(smg["cooldown_ticks"])
	var cones := PackedFloat32Array()
	for shot in free + 3:
		cones.append(burst.punch(interval * shot, smg, dt, 0.0))

	for shot in free + 1:
		_check_silent(is_zero_approx(cones[shot]),
			"la bala %d del burst sale limpia" % (shot + 1))

	_check(is_zero_approx(cones[free]),
		"las primeras %d balas de la SMG salen sin bloom" % (free + 1))
	_check(cones[free + 1] > 0.0,
		"de la %d en adelante el cono se abre (%.2f°)" % [free + 2, cones[free + 1]])
	_check(cones[free + 2] > cones[free + 1], "y sigue abriéndose tiro a tiro")

	# --- Corte de la ráfaga por pausa --------------------------------------
	var pause := int(smg["burst_reset_ticks"])
	var last := interval * (free + 2)
	burst.settle(last + pause - 1, smg, dt, true, 100000)
	_check(burst.burst() > 0, "un tick antes del corte la ráfaga sigue contando")
	burst.settle(last + pause, smg, dt, true, 100000)
	_check(burst.burst() == 0, "tras %d ticks sin disparar la ráfaga se corta" % pause)

	# Y con la ráfaga cortada las balas libres volvieron: el cono acumulado sigue
	# ahí (lo cierra la recuperación, no el corte), pero el próximo tiro no suma.
	var before := burst.amount_at(last + pause, smg, dt)
	var after := burst.punch(last + pause, smg, dt, 0.0)
	_check(is_equal_approx(after, before),
		"cortada la ráfaga, el primer tiro nuevo no suma bloom")

	# --- Recuperación exponencial ------------------------------------------
	var recovering := Bloom.new()
	for shot in 20:
		recovering.punch(interval * shot, smg, dt, 0.0)

	var hot := recovering.amount_at(interval * 19, smg, dt)
	var half := recovering.amount_at(interval * 19 + 30, smg, dt)
	var cold := recovering.amount_at(interval * 19 + 180, smg, dt)
	print("    SMG tras 20 tiros: %.2f° · medio segundo después %.2f° · a los 3 s %.2f°" % [
		hot, half, cold,
	])
	_check(half < hot * 0.5, "medio segundo sin disparar cierra más de la mitad del cono")
	_check(is_zero_approx(cold), "tres segundos lo cierran del todo")

	# [b]Independencia del frame rate.[/b] La forma cerrada que usa `amount_at` tiene
	# que dar lo mismo que aplicar el paso por tick 60 veces: si no, un cliente con
	# hipo recuperaría distinto que el servidor y los dos armarían otro ángulo.
	var single := Bloom.new()
	var stepped := Bloom.new()
	single.punch(0, smg, dt, 0.0)
	stepped.punch(0, smg, dt, 0.0)
	for tick in range(1, 61):
		stepped.settle(tick, smg, dt, true, 100000)

	_check(is_equal_approx(single.amount_at(60, smg, dt), stepped.amount_at(60, smg, dt)),
		"recuperar de a un tick y recuperar 60 de una dan el mismo cono")

	# --- Primer disparo preciso -------------------------------------------
	var quiet := 30
	var settling := Bloom.new()
	settling.punch(0, smg, dt, 0.0)
	settling.punch(interval, smg, dt, 0.0)
	settling.punch(interval * 2, smg, dt, 0.0)
	settling.punch(interval * 3, smg, dt, 0.0)

	settling.settle(interval * 3 + quiet, smg, dt, true, quiet)
	_check(settling.amount_at(interval * 3 + quiet, smg, dt) > 0.0,
		"moviéndose, esperar no limpia el cono de golpe")

	settling.settle(interval * 3 + quiet, smg, dt, false, quiet)
	_check(is_zero_approx(settling.amount_at(interval * 3 + quiet, smg, dt)),
		"quieto y sin disparar %d ticks, el cono vuelve a cero" % quiet)

	# --- Moverse ------------------------------------------------------------
	var moving := Bloom.new()
	var still_shot := moving.next(0, smg, dt, 0.0)
	var walk_shot := moving.next(0, smg, dt, 0.5)
	var run_shot := moving.next(0, smg, dt, 1.0)
	_check(walk_shot > still_shot and run_shot > walk_shot,
		"el cono crece con la velocidad (%.2f° / %.2f° / %.2f°)" % [
			still_shot, walk_shot, run_shot,
		])
	_check(run_shot <= float(smg["bloom_move"]) + 0.001,
		"y el castigo por moverse está acotado a %.1f°" % float(smg["bloom_move"]))
	_check(is_equal_approx(moving.next(0, smg, dt, 0.0), still_shot),
		"frenar lo saca en el mismo tick, sin recuperación de por medio")

	# Los escalones de velocidad: dos máquinas con velocidades apenas distintas
	# tienen que caer en el mismo cono, o la bala sale para dos lados.
	_check(is_equal_approx(
			Bloom.quantize_ratio(300.0, 420.0), Bloom.quantize_ratio(302.5, 420.0)),
		"dos velocidades casi iguales dan el mismo escalón de bloom")
	_check(is_equal_approx(Bloom.quantize_ratio(9999.0, 420.0), 1.0),
		"la velocidad se acota al máximo del arma")

	# --- Precisión absoluta del lanzacohetes --------------------------------
	_check(rocket["pinpoint"], "el lanzacohetes está marcado como pinpoint")
	for aim in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP]:
		_check_silent(is_zero_approx(Recoil.offset(77, 5, 0, aim, 12.0, rocket, 9.0)),
			"el cohete sale clavado a la mira apuntando a %s" % aim)

	_check(is_zero_approx(Recoil.offset(77, 5, 0, Vector2.RIGHT, 12.0, rocket, 9.0)),
		"ni el retroceso acumulado ni el bloom desvían al cohete")

	# --- Invariante de diseño ----------------------------------------------
	# El espejo del que ya existe para el retroceso, y hace falta por el mismo
	# motivo: con la recuperación por encima de cierto punto el bloom "anda" y
	# simplemente no llega a abrir nada. Es un cero silencioso — el sistema
	# funciona, el número existe, y sostener el gatillo no cuesta nada.
	#
	# El régimen sale de la recurrencia `a' = a * kept + per_shot`, cuyo punto fijo
	# es `per_shot / (1 - kept)`, acotado por el techo del arma. El cono que ve el
	# jugador es el de **antes** de sumar el tiro, o sea ese punto fijo por `kept`.
	# Estos son los grados que hay que mirar para ajustar el arma: `bloom_max` es un
	# techo de seguridad y en la mayoría no se toca nunca.
	for i in weapons.count():
		var def := weapons.get_def(i)
		if float(def["bloom_per_shot"]) <= 0.0:
			# Un arma sin apertura por disparo no tiene régimen que comprobar. Hoy es
			# solo el lanzacohetes, que es pinpoint.
			continue

		var kept: float = exp(-float(def["bloom_recovery"]) * float(int(def["cooldown_ticks"])) * dt)
		var steady: float = minf(float(def["bloom_max"]), float(def["bloom_per_shot"]) / maxf(0.0001, 1.0 - kept))
		var cone: float = steady * kept

		print("    %-16s en régimen: cono +%.2f° sobre %.1f° de dispersión (techo %.1f°)" % [
			def["id"], cone, float(def["spread_degrees"]), float(def["bloom_max"]),
		])
		# Medio grado: por debajo de eso, a la distancia a la que se pelea en este
		# mapa el desvío es de unos pocos píxeles y el jugador no lo puede percibir
		# ni administrar, así que el sistema no estaría haciendo nada.
		_check(cone > 0.5,
			"sostener el gatillo de %s abre el cono lo suficiente para notarse" % def["id"])
		# Y tiene que poder cerrarse: un arma cuyo cono no se recupera es un arma
		# que se rompe sola a los diez tiros y no vuelve nunca.
		_check_silent(float(def["bloom_recovery"]) > 0.0,
			"el cono de %s se recupera" % def["id"])

	weapons.free()


## [b]Lo más importante de todo el archivo.[/b] Dos máquinas tienen que calcular
## exactamente el mismo desvío para el mismo perdigón del mismo disparo, sin
## consultarse: si no, el servidor resuelve impactos que el tirador nunca vio.
func _check_determinism() -> void:
	print("Determinismo del desvío:")

	var weapons := Catalog.new()
	var shotgun := weapons.get_def(2)
	var aim := Vector2.RIGHT.rotated(0.4)

	var distinct := {}
	for pellet in int(shotgun["pellets"]):
		var a := Recoil.offset(1234, 7, pellet, aim, 3.0, shotgun)
		var b := Recoil.offset(1234, 7, pellet, aim, 3.0, shotgun)
		_check_silent(is_equal_approx(a, b), "el perdigón %d da lo mismo dos veces" % pellet)
		distinct[snappedf(a, 0.0001)] = true

	_check(distinct.size() == int(shotgun["pellets"]),
		"los %d perdigones salen con ángulos distintos" % int(shotgun["pellets"]))

	# Y el mismo perdigón de dos disparos distintos no puede salir igual, o la
	# dispersión sería un patrón fijo.
	var first := Recoil.offset(1234, 7, 3, aim, 3.0, shotgun)
	var later := Recoil.offset(1235, 7, 3, aim, 3.0, shotgun)
	_check(not is_equal_approx(first, later), "otro tick da otro desvío")

	# El retroceso empuja el caño hacia arriba de la pantalla para los dos lados.
	# Sin el signo por facing, apuntando a la izquierda empujaba hacia abajo.
	for direction in [Vector2.RIGHT, Vector2.LEFT]:
		# La pistola: dispersión chica y sin `pinpoint`. El cohete servía para esto
		# cuando su desvío era solo retroceso, pero ahora sale clavado a la mira por
		# diseño y con él este chequeo no comprobaría nada (ver _check_bloom).
		var pure := weapons.get_def(0)
		var angle: float = direction.angle() + Recoil.offset(99, 3, 0, direction, 8.0, pure)
		var lifted := Vector2.RIGHT.rotated(angle)
		_check(lifted.y < direction.y - 0.05,
			"apuntando a %s el retroceso levanta el caño" % (
				"la derecha" if direction == Vector2.RIGHT else "la izquierda"
			))

	weapons.free()


## Daño de área: máximo en el centro, cero en el borde, y medido contra la caja
## del jugador y no contra su centro.
func _check_blast() -> void:
	print("Explosión:")

	var radius := 110.0
	var max_damage := 70

	_check(Blast.damage_at(0.0, radius, max_damage) == max_damage,
		"en el centro hace el daño entero (%d)" % max_damage)
	_check(Blast.damage_at(radius, radius, max_damage) == 0, "en el borde exacto no hace nada")
	_check(Blast.damage_at(radius * 2.0, radius, max_damage) == 0, "más allá del radio, tampoco")

	var half := Blast.damage_at(radius * 0.5, radius, max_damage)
	print("    a media distancia: %d de %d" % [half, max_damage])
	_check(half == roundi(max_damage * 0.5), "a media distancia hace la mitad")

	# Decreciente en todo el recorrido: sin esto un "daño de área" podría tener
	# un escalón y sentirse arbitrario.
	var previous := max_damage + 1
	for step in 12:
		var d := Blast.damage_at(radius * float(step) / 11.0, radius, max_damage)
		_check_silent(d <= previous, "el daño no sube al alejarse")
		previous = d

	# Contra la caja: un cohete a los pies de alguien está a 24 px de su centro
	# pero a 0 de su cuerpo.
	var hitbox := Rect2(Vector2(-16, -24), Vector2(32, 48))
	var at_feet := Vector2(0, 24)
	_check(is_zero_approx(Blast.distance_to_rect(at_feet, hitbox)),
		"una explosión en los pies cuenta como distancia 0")
	_check(is_equal_approx(Blast.distance_to_rect(Vector2(50, 0), hitbox), 34.0),
		"de costado se mide contra el borde de la caja, no contra el centro")

	# Un arma sin explosión no puede hacer daño de área por accidente.
	_check(Blast.damage_at(0.0, 0.0, 70) == 0, "radio 0 no hace daño")
	_check(Blast.damage_at(0.0, radius, 0) == 0, "daño 0 no hace daño")


## El temblor de la explosión: la cuenta, y sobre todo que siga **conectado**.
##
## [b]Los dos chequeos de cableado son el motivo de que esto exista.[/b] El temblor
## se pide con `has_method("play")` sobre la cámara que esté mirando y se saltea en
## silencio si no la encuentra: es lo que permite que un servidor dedicado, que no
## tiene cámara, no se entere de nada. El costo de esa tolerancia es que si alguien
## le saca el script a la cámara o le borra el recurso a la explosión, el temblor
## simplemente deja de ocurrir y no hay ningún error que lo delate. Acá se mira la
## escena guardada sin instanciarla —instanciar al jugador necesita los autoloads,
## que en un `--script` no existen— así que el chequeo es barato y no levanta nada.
func _check_shake() -> void:
	print("Temblor de pantalla:")

	var shake: ScreenShake = _scene_property("res://scenes/explosion.tscn", "Explosion", "shake")
	_check(shake != null, "la explosión trae un temblor asignado")

	var camera_script: Variant = _scene_property("res://scenes/player.tscn", "Camera2D", "script")
	_check(
		camera_script != null and String((camera_script as Script).resource_path).ends_with("camera_shake.gd"),
		"la cámara del jugador sabe temblar"
	)

	if shake == null:
		return

	print("    %.1f px · %.2f s · %.0f Hz · se siente hasta %.0f px" % [
		shake.amplitude, shake.duration, shake.frequency, shake.reach,
	])

	_check(is_equal_approx(shake.strength_at(0.0), 1.0), "en el centro sacude entero")
	_check(is_zero_approx(shake.strength_at(shake.reach)), "en el borde del alcance no se siente")
	_check(is_zero_approx(shake.strength_at(shake.reach * 3.0)), "más lejos, tampoco")

	# Decreciente en todo el recorrido: un temblor que sube al alejarse informaría
	# lo contrario de lo que pasó.
	var previous := 1.1
	for step in 12:
		var strength := shake.strength_at(shake.reach * float(step) / 11.0)
		_check_silent(strength <= previous, "el temblor no crece al alejarse")
		previous = strength

	# Y que se apague solo: una cámara que queda corrida es peor que una que no
	# tiembla, porque la mira deja de coincidir con el centro de la pantalla.
	_check(is_zero_approx(shake.offset_at(shake.duration, 0.0).length()),
		"al terminar, la cámara queda exactamente en su lugar")

	var peak := 0.0
	for step in 60:
		peak = maxf(peak, shake.offset_at(shake.duration * float(step) / 59.0, 1.0).length())

	print("    desplazamiento máximo medido: %.2f px" % peak)
	# La amplitud es por eje, así que la diagonal puede llegar a valer raíz de dos
	# veces más. Lo que no puede es pasarse de ahí.
	_check(peak <= shake.amplitude * sqrt(2.0) + 0.001,
		"nunca se corre más que la amplitud declarada")
	_check(peak > shake.amplitude * 0.5, "y llega a moverse de verdad")

	# El casquillo es del arma y no del rig: un lanzacohetes no escupe latón.
	var weapons := Catalog.new()
	_check(not weapons.get_def(4)["casing"], "el lanzacohetes no tira casquillo")
	_check(weapons.get_def(1)["casing"], "la SMG sí")
	weapons.free()


## Valor de una propiedad tal como quedó **guardada** en una escena, sin
## instanciarla. Devuelve null si el nodo o la propiedad no están.
static func _scene_property(scene_path: String, node_name: String, property: String) -> Variant:
	var scene: PackedScene = load(scene_path)
	if scene == null:
		return null

	var state := scene.get_state()
	for node in state.get_node_count():
		if String(state.get_node_name(node)) != node_name:
			continue

		for i in state.get_node_property_count(node):
			if String(state.get_node_property_name(node, i)) == property:
				return state.get_node_property_value(node, i)

	return null


## Ningún proyectil puede morir de viejo antes de agotar su alcance.
##
## El techo de vida es una red de seguridad contra un proyectil que se quede
## quieto, no su vida útil: lo que tiene que matar a uno sano es agotar el
## alcance, y eso sí explota y sí hace daño.
##
## Con un techo fijo de 120 ticks, el lanzacohetes —el único proyectil lento del
## catálogo, 7 px por tick— se moría a los 840 px de los 1200 que le tocaban.
## Desaparecía en el aire sin explotar y sin hacerle daño a nadie. Ninguna de las
## otras pruebas lo agarró porque todas las demás armas van al doble o al triple
## de velocidad y les sobra margen.
func _check_lifetime() -> void:
	print("Vida del proyectil:")

	var weapons := Catalog.new()
	var ticktime := 1.0 / 60.0

	for i in weapons.count():
		var def := weapons.get_def(i)
		var speed: float = def["bullet_speed"]
		var reach: float = def["bullet_range"]
		var needed := reach / (speed * ticktime)
		var allowed := Catalog.lifetime_ticks(speed, reach, ticktime)

		print("    %-16s %5.1f px/tick · necesita %3.0f ticks para %.0f px · techo %d" % [
			def["id"], speed * ticktime, needed, reach, allowed,
		])
		_check(float(allowed) > needed,
			"el proyectil de %s llega a su alcance antes de morir de viejo" % def["id"])

	# Y que la red de seguridad siga existiendo para el caso que la justifica: un
	# proyectil quieto no se libera nunca por alcance, porque la distancia
	# recorrida deja de crecer.
	_check(Catalog.lifetime_ticks(0.0, 900.0, ticktime) > 0,
		"un proyectil quieto igual tiene un techo de vida")

	weapons.free()


# ---------------------------------------------------------------------------

func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)


## Para los chequeos que van adentro de un bucle: solo se reportan si fallan, o
## la salida se vuelve ilegible.
func _check_silent(condition: bool, description: String) -> void:
	if not condition:
		_failures += 1
		printerr("  [FALLA] %s" % description)
