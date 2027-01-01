extends SceneTree
## Verificación del banco de sonido entero. Se corre con:
##   godot --headless --script res://scripts/check_audio.gd
##
## [b]Este archivo existe por un error concreto.[/b] La primera versión de los
## sonidos de recarga funcionaba entera —los golpes salían, los streams cargaban,
## `playing` era true— y en la práctica no se escuchaba nada: los samples tenían
## 14-35 ms de cuerpo audible y -20 dB de energía, o sea que técnicamente sonaban y
## no había nada que oír. Ninguna prueba lo agarró porque todas verificaban que el
## sonido **existiera**, que es la pregunta equivocada.
##
## Así que acá se mide lo que importa: cuánta energía tiene cada archivo y cuánto
## dura la parte que se oye de verdad. Es la única forma de que un reemplazo de
## assets —que es lo que va a pasar con los diecinueve placeholders— no vuelva a
## meter esto sin que nadie se entere.
##
## Lo que **no** cubre, y hay que escuchar: si el sonido es bueno, si pega con el
## arma y si la mezcla entre los golpes está bien. Eso es oído y no se automatiza.

const Audio := preload("res://scripts/weapon_audio.gd")
const Choreo := preload("res://scripts/reload_choreography.gd")
const Catalog := preload("res://scripts/weapons.gd")
const Surface := preload("res://scripts/surface.gd")

## Piso de energía, en dB RMS, para cada clase de sonido.
##
## Salen de medir los placeholders una vez que se escucharon bien, con margen: no
## son un objetivo sino un piso, y estar por encima no garantiza nada. Un disparo
## tiene que pesar más que un golpe de recarga, y un roce de tela tiene permiso de
## ser apenas audible porque es relleno — pero no de ser silencio.
const SHOT_FLOOR_DB: float = -16.0
const IMPACT_FLOOR_DB: float = -18.0
const SOFT_FLOOR_DB: float = -28.0

## Cuánto pueden diferir en nivel las tomas de un mismo disparo.
const TAKES_MAX_SPREAD_DB: float = 3.0

## Cuánto dura la ventana con la que se mide el golpe de un disparo, en segundos.
##
## [b]Un disparo y una explosión se miden en su tramo más fuerte y no en el archivo
## entero.[/b] Promediar todo castiga la cola: el mismo disparo con medio segundo de
## ambiente atrás "pierde" 6 dB sin sonar un solo dB más bajo.
const LOUD_WINDOW: float = 0.1

## Cuánto tiene que durar la parte audible de un golpe, en milisegundos.
##
## [b]Es el número que faltaba.[/b] Un transitorio de 15 ms se mide fuerte —el pico
## es alto— y no se escucha: el oído necesita algo que dure para registrarlo como un
## sonido y no como un artefacto. Se mide como el tramo por encima de -20 dB del
## pico, que es aproximadamente lo que se percibe.
const MIN_BODY_MS: float = 40.0

## A partir de qué fracción del pico se considera que el sonido "está sonando".
const BODY_THRESHOLD: float = 0.1

## Cuántas veces el salto normal de la señal puede saltar la costura de un loop.
##
## En 3 hay margen de sobra para un empalme honesto y sigue agarrando el caso que
## importa: un loop cortado en crudo salta decenas de veces más.
const SEAM_MAX_RATIO: float = 3.0

var _failures: int = 0


func _process(_delta: float) -> bool:
	_check_shots()
	_check_reload_bank()
	_check_materials()
	_check_blast()
	_check_loops()

	print("")
	if _failures == 0:
		print("OK: el banco de sonido tiene nivel y cuerpo suficientes")
	else:
		printerr("FALLARON %d comprobaciones" % _failures)

	quit(1 if _failures > 0 else 0)
	return true


# ---------------------------------------------------------------------------

## Toda arma del catálogo tiene que sonar al disparar, y con su propio archivo.
##
## [b]Acá el archivo propio no es un lujo, es el requisito.[/b] El disparo es el
## sonido identitario de un arma y el tono derivado del tamaño no alcanza: una
## escopeta no es una pistola en grave. Por eso el disparo no tiene un archivo
## genérico del que caerse — si falta el del arma, esa arma es muda.
func _check_shots() -> void:
	print("Disparos:")

	var weapons := Catalog.new()
	for i in weapons.count():
		var def := weapons.get_def(i)
		var path := "%s%s/%s_%s.wav" % [Audio.BASE, Audio.SHOT, def["id"], Audio.FIRE]

		if not FileAccess.file_exists(path):
			_check(false, "%s no tiene sonido de disparo (%s)" % [def["id"], path])
			continue

		var levels: Array[float] = []
		for take in _take_paths(path):
			var m := _measure(take)
			if m.is_empty():
				_check(false, "%s: no se pudo leer %s" % [def["id"], take])
				continue

			levels.append(m["loud_db"])
			_check_silent(m["loud_db"] >= SHOT_FLOOR_DB,
				"%s tiene %.1f dB de golpe (piso %.1f)" % [
					take.get_file(), m["loud_db"], SHOT_FLOOR_DB,
				])
			_check_silent(m["body_ms"] >= MIN_BODY_MS,
				"%s dura %.0f ms audibles (mínimo %.0f)" % [
					take.get_file(), m["body_ms"], MIN_BODY_MS,
				])

			print("    %-20s %6.1f dB de golpe · %4.0f ms audibles de %4.0f" % [
				take.get_file().get_basename(), m["loud_db"], m["body_ms"], m["length_ms"],
			])

		# Tomas disparejas se oyen como un volumen que salta, no como variedad.
		if not levels.is_empty():
			_check_silent(levels.max() - levels.min() <= TAKES_MAX_SPREAD_DB,
				"las tomas de %s difieren %.1f dB (máximo %.1f)" % [
					def["id"], levels.max() - levels.min(), TAKES_MAX_SPREAD_DB,
				])

	_check(true, "las %d armas del catálogo suenan al disparar" % weapons.count())
	weapons.free()


## Los golpes de la recarga.
##
## Un golpe sin archivo no falla: no suena, y eso es una decisión válida —el banco
## es reemplazable y puede quedar a medias—. Lo que sí falla es un archivo que
## existe y no tiene nivel, que es el error silencioso que este archivo vino a
## impedir.
##
## [b]Los golpes se separan en dos clases con la misma lista que usa la camara.[/b]
## Si un golpe merece sacudir la pantalla es porque hay una pieza metálica llegando
## al final de su recorrido, y entonces también tiene que sonar a eso. Los demás son
## tela y tienen permiso de ser apenas audibles. Reusar `ReloadChoreography.IMPACTS`
## en vez de escribir la lista de nuevo es lo que evita que las dos se separen.
func _check_reload_bank() -> void:
	print("Recarga:")

	var impacts: Array = Choreo.IMPACTS
	var declared := {}
	for style in Choreo.styles():
		for key in Choreo.styles()[style]["keys"]:
			if key["beat"] != &"":
				declared[key["beat"]] = true

	var silent := PackedStringArray()
	for beat in declared:
		var path := "%s%s/%s.wav" % [Audio.BASE, Audio.RELOAD, beat]
		if not FileAccess.file_exists(path):
			silent.append(str(beat))
			continue

		var m := _measure(path)
		if m.is_empty():
			_check(false, "no se pudo leer %s" % path)
			continue

		var hard: bool = impacts.has(beat)
		var floor_db := IMPACT_FLOOR_DB if hard else SOFT_FLOOR_DB

		_check_silent(m["rms_db"] >= floor_db,
			"%s tiene %.1f dB de energía (piso %.1f)" % [beat, m["rms_db"], floor_db])

		if hard:
			_check_silent(m["body_ms"] >= MIN_BODY_MS,
				"%s dura %.0f ms audibles (mínimo %.0f)" % [
					beat, m["body_ms"], MIN_BODY_MS,
				])

		print("    %-14s %-7s %6.1f dB rms · %4.0f ms audibles de %4.0f" % [
			beat, "golpe" if hard else "tela",
			m["rms_db"], m["body_ms"], m["length_ms"],
		])

	_check(true, "los golpes con sonido tienen nivel y cuerpo")

	if not silent.is_empty():
		print("    sin archivo (no suenan, y está permitido): %s" % " ".join(silent))


## Cada material del escenario tiene que tener su impacto y su paso.
##
## [b]Un material sin sonido es peor que no tener materiales.[/b] El sistema le
## promete al jugador que puede distinguir de qué está hecho lo que pisa y lo que le
## pega; un material que cae en silencio rompe esa promesa justo donde importa —el
## rincón sigiloso— y parece un bug de audio y no una decisión.
##
## Se recorre `Surface.MATERIALS` y no una lista propia: agregar un material y
## olvidarse del sonido es exactamente el error que esto tiene que agarrar.
func _check_materials() -> void:
	print("Materiales:")

	for material in Surface.MATERIALS:
		var impact := "%s%s/%s.wav" % [Audio.BASE, Audio.IMPACT, material]
		var step := "%s%s/%s.wav" % [Audio.BASE, Audio.STEP, material]

		var mi := _measure(impact) if FileAccess.file_exists(impact) else {}
		var ms := _measure(step) if FileAccess.file_exists(step) else {}

		_check_silent(not mi.is_empty(), "%s tiene sonido de impacto" % material)
		_check_silent(not ms.is_empty(), "%s tiene sonido de paso" % material)
		if mi.is_empty() or ms.is_empty():
			continue

		for take in _take_paths(impact):
			var m := _measure(take)
			_check_silent(not m.is_empty() and m["loud_db"] >= IMPACT_FLOOR_DB,
				"%s no llega al piso de %.1f dB" % [take.get_file(), IMPACT_FLOOR_DB])

		# El impacto es un golpe y le corresponde el piso de los golpes. El paso no:
		# es débil por diseño, y su contención está en la mezcla (ver la categoría
		# `step`), así que acá solo se le exige no ser silencio.
		_check_silent(ms["rms_db"] >= SOFT_FLOOR_DB,
			"el paso en %s tiene %.1f dB (piso %.1f)" % [
				material, ms["rms_db"], SOFT_FLOOR_DB,
			])

		print("    %-10s impacto %6.1f dB / %3.0f ms · paso %6.1f dB / %3.0f ms · %+.0f dB" % [
			material, mi["loud_db"], mi["body_ms"], ms["rms_db"], ms["body_ms"],
			Surface.volume_db(material),
		])

	_check(true, "los %d materiales suenan al impacto y al pisarse" % Surface.MATERIALS.size())

	# Y el orden tiene que respetar la idea: la goma es el material sigiloso, así que
	# su paso tiene que ser el más callado de todos. Si un día alguien sube ese
	# número "para que se escuche algo", el sigilo deja de existir en silencio.
	var quietest := ""
	var lowest := 999.0
	for material in Surface.MATERIALS:
		var total := Surface.volume_db(material)
		var path := "%s%s/%s.wav" % [Audio.BASE, Audio.STEP, material]
		if FileAccess.file_exists(path):
			var m := _measure(path)
			if not m.is_empty():
				total += m["rms_db"]

		if total < lowest:
			lowest = total
			quietest = material

	_check(quietest == "goma",
		"el paso más callado es el de goma (es %s)" % quietest)


## La explosión: un solo evento, y el sonido más grande del juego.
func _check_blast() -> void:
	print("Explosión:")

	var path := "%s%s/%s.wav" % [Audio.BASE, Audio.BLAST, Audio.EXPLOSION]
	if not FileAccess.file_exists(path):
		_check(false, "falta %s" % path)
		return

	for take in _take_paths(path):
		var m := _measure(take)
		if m.is_empty():
			_check(false, "no se pudo leer %s" % take)
			continue

		_check(m["loud_db"] >= SHOT_FLOOR_DB,
			"%s tiene %.1f dB de golpe (piso %.1f)" % [
				take.get_file(), m["loud_db"], SHOT_FLOOR_DB,
			])
		# Una explosión sin cola larga se lee como un portazo. Es el único sonido del
		# juego al que se le exige duración y no solo cuerpo.
		_check(m["length_ms"] >= 600.0,
			"y dura %.0f ms (mínimo 600: sin cola no se lee como explosión)" % m["length_ms"])


## Los loops.
##
## [b]A un loop se le mide una cosa más que a un golpe: la costura.[/b] Si la última
## muestra no se parece a la primera, cada vuelta hace un click, y un click cada dos
## segundos es lo más delator que hay — se escucha como un defecto, no como un motor.
## Se compara el promedio de los bordes contra el nivel del archivo.
func _check_loops() -> void:
	print("Loops:")

	for name: String in ["jetpack", "lanzallamas"]:
		_check_loop(name)


func _check_loop(name: String) -> void:
	var path := "%s%s/%s.wav" % [Audio.BASE, Audio.LOOP, name]
	if not FileAccess.file_exists(path):
		_check(false, "falta %s" % path)
		return

	var m := _measure(path)
	if m.is_empty():
		_check(false, "no se pudo leer %s" % path)
		return

	_check(m["rms_db"] >= SOFT_FLOOR_DB,
		"el loop %s tiene %.1f dB de energía" % [name, m["rms_db"]])
	_check(m["length_ms"] >= 900.0,
		"y dura %.0f ms (un loop corto se escucha repetir)" % m["length_ms"])
	# [b]La costura se compara contra el salto normal entre dos muestras vecinas, no
	# contra el nivel del archivo.[/b] Esto es ruido: dos muestras seguidas ya se
	# diferencian tanto como el nivel de la señal, así que exigirle a la costura
	# quedar "por debajo del RMS" es una prueba que ningún loop de ruido puede pasar
	# y que además no mide nada. Lo que importa es que el empalme no se distinga del
	# material: si salta como salta cualquier par de muestras, no hay costura que oír.
	_check(m["seam_ratio"] <= SEAM_MAX_RATIO,
		"la costura salta %.2f veces lo que salta la señal (máximo %.1f)" % [
			m["seam_ratio"], SEAM_MAX_RATIO,
		])


# ---------------------------------------------------------------------------

## Las tomas de un sonido, con la misma convención que WeaponAudio: `x.wav`, `x_2.wav`...
func _take_paths(path: String) -> PackedStringArray:
	var paths := PackedStringArray()
	var next := path
	while FileAccess.file_exists(next):
		paths.append(next)
		next = "%s_%d.wav" % [path.get_basename(), paths.size() + 1]

	return paths


## Mide un .wav: energía, cuánto dura la parte audible y cuánto dura entero.
##
## [b]Lee el archivo crudo y no el recurso importado.[/b] El importador de Godot
## comprime a QOA, así que `AudioStreamWAV.data` no son muestras que se puedan
## sumar. El `.wav` de origen sí está en el disco y es PCM de 16 bits, que es
## exactamente lo que hace falta para medir. La contra es que esto solo corre desde
## el proyecto y no desde un build exportado, y está bien: es una prueba.
func _measure(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}

	var bytes := file.get_buffer(file.get_length())
	file.close()

	if bytes.size() < 44 or bytes.slice(0, 4).get_string_from_ascii() != "RIFF":
		return {}

	# Se recorren los bloques en vez de asumir que el de datos arranca en 44: un
	# editor de audio puede meter metadatos en el medio y ahí la cuenta fija lee
	# basura como si fueran muestras.
	var rate := 44100
	var channels := 1
	var bits := 16
	var data_at := -1
	var data_size := 0
	var pos := 12

	while pos + 8 <= bytes.size():
		var id := bytes.slice(pos, pos + 4).get_string_from_ascii()
		var size := int(bytes.decode_u32(pos + 4))
		if size < 0:
			break

		if id == "fmt ":
			channels = int(bytes.decode_u16(pos + 10))
			rate = int(bytes.decode_u32(pos + 12))
			bits = int(bytes.decode_u16(pos + 22))
		elif id == "data":
			data_at = pos + 8
			data_size = mini(size, bytes.size() - data_at)

		pos += 8 + size + (size & 1)

	if data_at < 0 or bits != 16 or data_size <= 0:
		return {}

	var count := data_size / 2
	var peak := 0.0
	var energy := 0.0
	var samples := PackedFloat32Array()
	samples.resize(count)

	for i in count:
		var v := float(bytes.decode_s16(data_at + i * 2)) / 32768.0
		samples[i] = v
		peak = maxf(peak, absf(v))
		energy += v * v

	if count <= 0 or peak <= 0.0:
		return {}

	var threshold := peak * BODY_THRESHOLD
	var loud := 0
	for v in samples:
		if absf(v) > threshold:
			loud += 1

	var window := mini(count, int(LOUD_WINDOW * rate) * channels)
	var sum := 0.0
	var loudest := 0.0
	for i in count:
		sum += samples[i] * samples[i]
		if i >= window:
			sum -= samples[i - window] * samples[i - window]
		loudest = maxf(loudest, sum)

	var frames := float(count) / float(maxi(1, channels))
	# La costura: cuánto se despega la última muestra de la primera, medido contra
	# cuánto se despegan dos muestras vecinas cualesquiera. En un sonido de un solo
	# golpe no significa nada —los dos bordes son silencio— y en un loop es lo que
	# decide si se escucha el empalme en cada vuelta.
	var seam := absf(samples[count - 1] - samples[0])
	var neighbour := 0.0
	for i in count - 1:
		neighbour += absf(samples[i + 1] - samples[i])

	neighbour = maxf(neighbour / float(maxi(1, count - 1)), 0.000001)

	return {
		"rms_db": 20.0 * log(sqrt(energy / count)) / log(10.0),
		"loud_db": 20.0 * log(sqrt(loudest / window)) / log(10.0),
		"body_ms": 1000.0 * float(loud) / float(maxi(1, channels)) / float(rate),
		"length_ms": 1000.0 * frames / float(rate),
		"seam_ratio": seam / neighbour,
	}


func _check(condition: bool, description: String) -> void:
	if condition:
		print("  [ok]    %s" % description)
		return

	_failures += 1
	printerr("  [FALLA] %s" % description)


## Para los chequeos que van adentro de un bucle: solo se reportan si fallan, o la
## salida se vuelve ilegible.
func _check_silent(condition: bool, description: String) -> void:
	if not condition:
		_failures += 1
		printerr("  [FALLA] %s" % description)
