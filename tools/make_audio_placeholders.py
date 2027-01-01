# -*- coding: utf-8 -*-
"""Genera los placeholders de audio que quedan: recarga y pasos.

Los disparos, las explosiones, los impactos y el jetpack ya no salen de aca: ver
tools/make_audio_grabado.py y audio/FUENTES.md.

    python tools/make_audio_placeholders.py     (desde la raiz del proyecto)

POR QUE ESTO EXISTE. El sistema de sonido de la recarga esta terminado y cada
golpe de la coreografia ya pide el suyo (ver scripts/weapon_audio.gd), pero no
hay assets de verdad. Un AudioStreamPlayer sin stream es peor que nada porque
parece que esta hecho, asi que en vez de dejarlo mudo se sintetizan sonidos
plausibles: se oye la recarga entera, con sus tiempos y su mezcla, y se puede
ajustar el sistema hoy en vez de cuando lleguen los WAV buenos.

SON PLACEHOLDERS Y SE TIRAN. Cuando haya sonidos de banco, se reemplaza el .wav
del mismo nombre en audio/reload/ y no hay que tocar una linea de codigo: el
banco carga por nombre de golpe. Este archivo queda como documentacion de que
esos catorce archivos no son arte, son andamiaje — y para poder regenerarlos si
alguien los borra.

Sin dependencias y reproducible: correrlo de nuevo da byte por byte lo mismo.
"""
import math, os, random, struct, wave

SR = 44100

# Donde va cada categoria. El codigo busca en audio/<categoria>/ (ver
# scripts/weapon_audio.gd), asi que esto tiene que coincidir con eso.
RELOAD_DIR = os.path.join("audio", "reload")
STEP_DIR = os.path.join("audio", "step")

# Los materiales del escenario. Tienen que ser los mismos que Surface.MATERIALS:
# el paso se busca por nombre de material (audio/step/metal.wav).
MATERIALS = ["concreto", "metal", "madera", "goma"]

def lowpass(x, fc):
    a = 1.0 - math.exp(-2.0 * math.pi * fc / SR)
    y, prev = [], 0.0
    for v in x:
        prev += a * (v - prev)
        y.append(prev)
    return y

def highpass(x, fc):
    lp = lowpass(x, fc)
    return [a - b for a, b in zip(x, lp)]

def frames(dur):
    return int(SR * dur)

def noise(dur, decay, lp=None, hp=None, curve=1.0):
    n = frames(dur)
    out = [random.uniform(-1.0, 1.0) for _ in range(n)]
    if lp: out = lowpass(out, lp)
    if hp: out = highpass(out, hp)
    for i in range(n):
        env = math.exp(-decay * i / SR) ** curve
        out[i] *= env
    return out

def metal(freqs, dur, decay):
    """Anillo metálico: parciales inarmónicos que decaen."""
    n = frames(dur)
    out = [0.0] * n
    for k, f in enumerate(freqs):
        amp = 1.0 / (1.0 + k * 0.7)
        phase = random.uniform(0.0, math.tau)
        for i in range(n):
            out[i] += amp * math.sin(math.tau * f * i / SR + phase) * math.exp(-decay * i / SR)
    return out

def thunk(f0, dur, decay=40.0, drop=0.35):
    """Golpe grave: la frecuencia cae, que es lo que suena a masa y no a pitido."""
    n = frames(dur)
    out, phase = [0.0] * n, 0.0
    for i in range(n):
        f = f0 * (1.0 - drop * i / n)
        phase += math.tau * f / SR
        out[i] = math.sin(phase) * math.exp(-decay * i / SR)
    return out

def place(layer, delay):
    """Corre una capa en el tiempo. Es lo que hace que un golpe suene a mecanismo:
    un cargador que entra son tres cosas —el roce, el asiento y el pestillo— y
    ninguna ocurre en el mismo instante."""
    return [0.0] * frames(delay) + layer

def swell(x, attack):
    """Rampa de entrada. Un raspado empieza suave; un golpe, no."""
    n = frames(attack)
    for i in range(min(n, len(x))):
        x[i] *= (i / n) ** 0.6
    return x

def mix(*layers):
    n = max(len(l) for l in layers)
    out = [0.0] * n
    for l in layers:
        for i, v in enumerate(l):
            out[i] += v
    return out

def gain(x, g):
    return [v * g for v in x]

def normalize(x, peak):
    top = max(abs(v) for v in x) or 1.0
    return [v * peak / top for v in x]

def punch(x, drive):
    """Saturacion suave. Sube la energia sin pasar el techo.

    POR QUE HACE FALTA. Un golpe tiene un pico enorme y muy poca energia detras
    (factor de cresta alto), asi que al normalizar contra el techo queda con un
    RMS bajisimo: se ve fuerte en el archivo y no se escucha. La saturacion le
    aplasta el pico y le deja subir el nivel, y de paso le agrega armonicos, que es
    lo que hace que un clack suene grabado y no sintetizado."""
    x = normalize(x, 0.9)
    k = math.tanh(drive)
    return [math.tanh(drive * v) / k for v in x]

def to_rms(x, target_db, ceiling=0.95):
    """Normaliza por energia y no por pico, con techo.

    POR QUE IMPORTA. Normalizar por pico deja todos los archivos "a 0,7" y suena
    cualquier cosa: un click de 15 ms con pico 0,7 es inaudible y un golpe de
    150 ms con el mismo pico revienta. Lo que el oido escucha es la energia, y
    eso es el RMS. El techo esta para no clipear."""
    n = len(x)
    rms = math.sqrt(sum(v * v for v in x) / n) or 1e-9
    g = (10.0 ** (target_db / 20.0)) / rms
    top = max(abs(v) for v in x) * g
    if top > ceiling:
        g *= ceiling / top
    return [v * g for v in x]

def declick(x, ms=0.6):
    """Rampa mínima en las dos puntas: sin esto el corte hace un 'pop' propio."""
    n = int(SR * ms / 1000.0)
    for i in range(min(n, len(x))):
        f = i / n
        x[i] *= f
        x[-1 - i] *= f
    return x

def write(folder, name, samples, target_db=-14.0, drive=0.0):
    if drive > 0.0:
        samples = punch(samples, drive)

    data = declick(to_rms(samples, target_db))
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, name + ".wav")
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(b"".join(
            struct.pack("<h", max(-32767, min(32767, int(v * 32767)))) for v in data
        ))
    return path, len(data) / SR

# --- las recetas -----------------------------------------------------------
# Cada golpe es un mecanismo, y un mecanismo no hace UN ruido: hace dos o tres
# separados por milisegundos —el roce, el asiento, el pestillo— y el oido los
# junta en un solo evento con textura. Ponerlos todos en t=0 daba un tic seco de
# 15 ms que en el juego no se escuchaba: sonaba, pero no habia nada que oir.
#
# Los decaimientos van en 1/segundos: 20 es un golpe con cola, 120 es un tic.
RECIPES = {
    # Cargador que se suelta: pestillo, plastico bajando y un golpecito seco.
    "mag_out": lambda: mix(
        gain(noise(0.06, 45.0, hp=1600.0), 0.9),
        gain(metal([1850.0, 2670.0, 3900.0], 0.16, 26.0), 0.35),
        place(gain(noise(0.09, 30.0, lp=3000.0, hp=400.0), 0.5), 0.03),
    ),
    # Cargador que entra: roce, asiento con masa y pestillo que cierra. Es el golpe
    # con mas cuerpo de la recarga y el que mas se tiene que oir.
    "mag_in": lambda: mix(
        gain(swell(noise(0.05, 30.0, lp=3000.0, hp=500.0), 0.02), 0.45),
        place(gain(thunk(150.0, 0.26, 16.0), 1.0), 0.025),
        place(gain(noise(0.07, 34.0, lp=4200.0, hp=300.0), 0.7), 0.025),
        place(gain(metal([880.0, 1390.0, 2100.0], 0.18, 22.0), 0.35), 0.03),
        place(gain(noise(0.04, 60.0, hp=2500.0), 0.35), 0.06),
    ),
    # Palmada para asentarlo: mano, no metal. Nada de anillo, y con cuerpo grave.
    "slap": lambda: mix(
        gain(noise(0.14, 26.0, lp=1300.0), 1.0),
        gain(thunk(190.0, 0.13, 26.0), 0.45),
    ),
    # Corredera de pistola: raspa, y despues cierra de golpe. El sonido mas agudo
    # y mas seco del juego, pero seco no quiere decir corto.
    "slide": lambda: mix(
        gain(swell(noise(0.035, 70.0, hp=2500.0), 0.012), 0.5),
        place(gain(noise(0.05, 55.0, hp=3000.0), 0.85), 0.032),
        place(gain(metal([2250.0, 3380.0, 4750.0, 6100.0], 0.2, 28.0), 0.6), 0.032),
    ),
    # Cerrojo: la misma familia que la corredera, mas grave, mas lento y mas pesado.
    "bolt": lambda: mix(
        gain(swell(noise(0.045, 50.0, hp=1200.0), 0.015), 0.5),
        place(gain(noise(0.06, 40.0, hp=1500.0), 0.8), 0.04),
        place(gain(metal([1120.0, 1730.0, 2450.0], 0.28, 18.0), 0.7), 0.04),
        place(gain(thunk(175.0, 0.16, 26.0), 0.55), 0.04),
    ),
    # Cartucho que entra en la portilla: el pulgar lo empuja y el tubo suena hueco.
    "shell_in": lambda: mix(
        gain(noise(0.05, 38.0, lp=2600.0, hp=400.0), 0.5),
        place(gain(noise(0.06, 42.0, lp=3400.0, hp=600.0), 0.9), 0.02),
        place(gain(metal([720.0, 1130.0], 0.17, 26.0), 0.5), 0.02),
    ),
    # Bombeo: dos tiempos. Atras abre, adelante cierra, y el que cierra pesa mas.
    "pump_back": lambda: mix(
        gain(noise(0.05, 40.0, lp=5000.0, hp=900.0), 0.8),
        place(gain(metal([1480.0, 2260.0], 0.18, 24.0), 0.5), 0.01),
        place(gain(noise(0.05, 45.0, lp=4000.0, hp=800.0), 0.6), 0.045),
    ),
    "pump_forward": lambda: mix(
        gain(swell(noise(0.05, 40.0, lp=6000.0, hp=700.0), 0.02), 0.6),
        place(gain(noise(0.07, 32.0, lp=6000.0, hp=600.0), 1.0), 0.045),
        place(gain(metal([1320.0, 1980.0, 2900.0], 0.3, 17.0), 0.6), 0.045),
        place(gain(thunk(140.0, 0.22, 18.0), 0.8), 0.045),
    ),
    # Cohete entrando al tubo: un raspado largo, que crece y termina apoyando.
    "tube_load": lambda: mix(
        gain(swell(noise(0.3, 8.0, lp=2100.0, hp=250.0, curve=0.8), 0.09), 1.0),
        place(gain(noise(0.06, 35.0, lp=1800.0, hp=300.0), 0.5), 0.24),
    ),
    # Y el asiento final: lo mas grave del banco, con cola.
    "tube_seat": lambda: mix(
        gain(thunk(95.0, 0.34, 11.0), 1.0),
        gain(noise(0.1, 30.0, lp=2600.0, hp=200.0), 0.6),
        place(gain(metal([620.0, 940.0], 0.3, 15.0), 0.35), 0.02),
    ),
    # Los tres de tela: la mano yendo a buscar, el arma bajando y el arma volviendo.
    # Son los que hacen que la recarga suene continua en vez de a golpes sueltos, y
    # van deliberadamente por debajo: son relleno, no informacion.
    "reach": lambda: gain(swell(noise(0.2, 11.0, lp=1900.0, hp=380.0, curve=0.7), 0.04), 1.0),
    "shell_grab": lambda: gain(swell(noise(0.16, 14.0, lp=2200.0, hp=420.0, curve=0.7), 0.03), 1.0),
    "lower": lambda: gain(swell(noise(0.26, 9.0, lp=1500.0, hp=300.0, curve=0.7), 0.06), 1.0),
    "settle": lambda: gain(swell(noise(0.18, 12.0, lp=1700.0, hp=350.0, curve=0.7), 0.04), 1.0),
}

# Energia objetivo de cada sonido, en dB RMS. La mezcla se decide aca y no en el
# juego: el codigo tiene un solo volumen para todo el banco (WeaponAudio.VOLUME_DB)
# porque la diferencia entre un golpe y un roce es del sonido, no del sistema.
#
# La tela va 8 dB por debajo de los golpes: tiene que llenar los huecos sin
# competir con lo que informa.
LEVELS = {
    "mag_in": -12.0, "pump_forward": -12.0, "tube_seat": -12.5,
    "bolt": -13.0, "slide": -13.5, "shell_in": -13.5, "pump_back": -13.5,
    "mag_out": -14.0, "slap": -15.0, "tube_load": -17.0,
    "reach": -22.0, "shell_grab": -21.0, "lower": -22.0, "settle": -23.0,
}

# Cuanta saturacion lleva cada uno. Los golpes la necesitan; la tela no, porque no
# tiene pico que aplastar y saturarla solo la haria sonar sucia.
DRIVE = {
    "mag_in": 3.2, "mag_out": 2.8, "slap": 2.2, "slide": 3.4, "bolt": 3.4,
    "shell_in": 3.0, "pump_back": 2.8, "pump_forward": 3.6, "tube_seat": 2.6,
    "tube_load": 1.4,
}

# ---------------------------------------------------------------------------
# Pasos
#
# DEBILES A PROPOSITO. Con seis jugadores corriendo, un paso con presencia de
# disparo convierte la partida en un redoble. La contencion va en tres lugares y no
# en uno: estos samples son cortos y sin cola, la categoria los reproduce muy abajo
# de volumen, y su alcance es el mas corto del juego (ver WeaponAudio.CATEGORIES).
#
# La diferencia entre materiales igual tiene que leerse, porque es lo que hace que
# se pueda escuchar POR DONDE viene alguien.
STEPS = {
    "concreto": lambda: mix(
        gain(noise(0.045, 60.0, lp=3200.0, hp=250.0), 1.0),
        gain(thunk(150.0, 0.06, 60.0), 0.35),
    ),
    # Chapa: el paso mas delator del juego. Resuena.
    "metal": lambda: mix(
        gain(noise(0.04, 70.0, lp=6000.0, hp=700.0), 0.9),
        gain(metal([1150.0, 1720.0, 2450.0], 0.2, 26.0), 0.5),
    ),
    "madera": lambda: mix(
        gain(noise(0.05, 55.0, lp=2600.0, hp=300.0), 0.9),
        gain(metal([330.0, 500.0], 0.13, 40.0), 0.4),
        gain(thunk(130.0, 0.08, 50.0), 0.4),
    ),
    # Goma: un roce y nada mas. Es el unico paso que no tiene golpe.
    "goma": lambda: gain(noise(0.07, 45.0, lp=1100.0, hp=180.0, curve=0.8), 1.0),
}

STEP_LEVELS = {"concreto": -16.0, "metal": -15.0, "madera": -16.5, "goma": -21.0}
STEP_DRIVE = {"concreto": 2.4, "metal": 2.6, "madera": 2.4, "goma": 0.0}

print("recarga:")
for i, (name, recipe) in enumerate(sorted(RECIPES.items())):
    random.seed(1000 + i)  # reproducible
    path, dur = write(RELOAD_DIR, name, recipe(), LEVELS.get(name, -14.0),
                      DRIVE.get(name, 0.0))
    print("  %-14s %5.0f ms  %6d bytes" % (name, dur * 1000, os.path.getsize(path)))

print("pasos:")
for i, name in enumerate(MATERIALS):
    random.seed(5000 + i)
    path, dur = write(STEP_DIR, name, STEPS[name](),
                      STEP_LEVELS[name], STEP_DRIVE[name])
    print("  %-14s %5.0f ms  %6d bytes" % (name, dur * 1000, os.path.getsize(path)))

# ---------------------------------------------------------------------------
# Armas de mano y botin
#
# Un golpe es aire que se corta: ruido que crece y se va, mas grave cuanto mas pesa
# el arma. Lo que diferencia al filo fino es el anillo de metal.
def motor(duration, hz):
    """Motosierra: dientes de sierra con el paso del motor encima."""
    out = []
    n = int(SR * duration)
    for i in range(n):
        t = i / SR
        f = hz * (1.0 + 0.10 * math.sin(TAU_ * 21.0 * t))
        v = ((t * f) % 1.0) * 2.0 - 1.0
        v += 0.6 * (((t * f * 2.51) % 1.0) * 2.0 - 1.0)
        out.append(v * (0.75 + 0.25 * random.random()))
    return out

TAU_ = 2.0 * math.pi
SHOT_DIR = os.path.join(os.path.dirname(RELOAD_DIR), "shot")
LOOT_DIR = os.path.join(os.path.dirname(RELOAD_DIR), "loot")

MELEE = {
    "hacha_fire": lambda: mix(
        gain(swell(noise(0.26, 9.0, lp=1500.0, hp=160.0, curve=0.8), 0.07), 1.0),
        place(gain(thunk(110.0, 0.14, 24.0), 0.5), 0.07),
    ),
    "cuchilla_fire": lambda: mix(
        gain(swell(noise(0.16, 16.0, lp=3200.0, hp=450.0, curve=0.8), 0.04), 1.0),
        place(gain(metal([1900.0, 2840.0], 0.12, 34.0), 0.22), 0.03),
    ),
    "katana_fire": lambda: mix(
        gain(swell(noise(0.22, 12.0, lp=6500.0, hp=1100.0, curve=0.8), 0.06), 1.0),
        place(gain(metal([3100.0, 4650.0, 6200.0], 0.3, 14.0), 0.2), 0.02),
    ),
    "motosierra_fire": lambda: mix(
        gain(motor(0.17, 98.0), 0.8),
        gain(noise(0.17, 6.0, lp=5000.0, hp=700.0), 0.35),
    ),
}
LOOT = {
    # Traba, tapa que sube, y un acorde corto: hay premio.
    "abrir": lambda: mix(
        gain(noise(0.05, 45.0, hp=1500.0), 0.9),
        place(gain(thunk(120.0, 0.22, 16.0), 1.0), 0.05),
        place(gain(swell(noise(0.2, 11.0, lp=1800.0, hp=250.0), 0.08), 0.5), 0.06),
        place(gain(metal([784.0, 1175.0, 1568.0], 0.6, 6.0), 0.4), 0.16),
    ),
    "agarrar": lambda: mix(
        gain(noise(0.05, 50.0, lp=4000.0, hp=500.0), 0.8),
        gain(metal([988.0, 1480.0], 0.3, 12.0), 0.5),
        place(gain(metal([1318.0, 1976.0], 0.35, 10.0), 0.4), 0.07),
    ),
}

for folder, bank, level in ((SHOT_DIR, MELEE, -13.0), (LOOT_DIR, LOOT, -13.0)):
    print(folder)
    for i, (name, recipe) in enumerate(sorted(bank.items())):
        random.seed(9000 + i)
        path, dur = write(folder, name, recipe(), level, 2.0)
        print("  %-16s %5.0f ms  %6d bytes" % (name, dur * 1000, os.path.getsize(path)))

# Curaciones. Aparte del resto del botin para no correrles la semilla a los de arriba.
CURAS = {
    # Pinchazo y aire a presion.
    "inyeccion": lambda: mix(
        gain(noise(0.04, 60.0, lp=6000.0, hp=1200.0), 0.8),
        place(gain(swell(noise(0.28, 9.0, lp=5200.0, hp=900.0), 0.06), 0.8), 0.03),
        place(gain(metal([660.0, 990.0], 0.35, 9.0), 0.4), 0.14),
    ),
    # Cierre de la valija y un acorde que sube.
    "botiquin": lambda: mix(
        gain(noise(0.05, 45.0, lp=3500.0, hp=400.0), 0.9),
        gain(thunk(150.0, 0.16, 22.0), 0.7),
        place(gain(metal([523.0, 784.0], 0.4, 8.0), 0.45), 0.08),
        place(gain(metal([784.0, 1046.0], 0.5, 7.0), 0.45), 0.2),
    ),
    # El boton, el motor y la ampolla que cae en la bandeja.
    "maquina": lambda: mix(
        gain(noise(0.03, 70.0, hp=1500.0), 0.7),
        place(gain(motor(0.18, 62.0), 0.25), 0.04),
        place(gain(thunk(170.0, 0.14, 26.0), 1.0), 0.24),
        place(gain(metal([1568.0, 2350.0], 0.3, 13.0), 0.35), 0.25),
    ),
}
for i, (name, recipe) in enumerate(sorted(CURAS.items())):
    random.seed(9500 + i)
    path, dur = write(LOOT_DIR, name, recipe(), -13.0, 2.0)
    print("  %-16s %5.0f ms  %6d bytes" % (name, dur * 1000, os.path.getsize(path)))

# El teletransporte: una carga que sube, el salto y una cola que cae.
def barrido(duration, f0, f1, decay):
    out, phase = [], 0.0
    n = int(SR * duration)
    for i in range(n):
        t = i / n
        phase += TAU_ * (f0 * (f1 / f0) ** t) / SR
        out.append((math.sin(phase) + 0.35 * math.sin(2.01 * phase)) * math.exp(-decay * t))
    return out

random.seed(9700)
path, dur = write(LOOT_DIR, "teletransporte", mix(
    gain(swell(barrido(0.22, 180.0, 1500.0, 0.6), 0.12), 0.7),
    gain(swell(noise(0.4, 7.0, lp=5200.0, hp=600.0), 0.16), 0.5),
    place(gain(thunk(80.0, 0.25, 14.0), 0.9), 0.17),
    place(gain(barrido(0.4, 1250.0, 260.0, 4.5), 0.5), 0.18),
), -13.0, 2.0)
print("  %-16s %5.0f ms  %6d bytes" % ("teletransporte", dur * 1000, os.path.getsize(path)))

# La granada: el seguro y el brazo que revolea, y el golpe seco de una lata llena.
GRANADA = {
    "granada_tirar": lambda: mix(
        gain(metal([2100.0, 3300.0], 0.12, 34.0), 0.5),
        place(gain(swell(noise(0.2, 12.0, lp=2600.0, hp=320.0, curve=0.8), 0.06), 1.0), 0.03),
    ),
    "granada_rebote": lambda: mix(
        gain(thunk(210.0, 0.09, 38.0), 1.0),
        gain(metal([620.0, 1130.0, 1790.0], 0.14, 30.0), 0.5),
        gain(noise(0.02, 90.0, hp=1200.0), 0.5),
    ),
}
for i, (name, recipe) in enumerate(sorted(GRANADA.items())):
    random.seed(9800 + i)
    path, dur = write(LOOT_DIR, name, recipe(), -13.0, 2.0)
    print("  %-16s %5.0f ms  %6d bytes" % (name, dur * 1000, os.path.getsize(path)))

# La molotov: el vidrio que se parte y la nafta que agarra. Y el fuego, para repetir.
random.seed(9900)
path, dur = write(LOOT_DIR, "molotov_rompe", mix(
    gain(noise(0.05, 60.0, hp=2500.0), 1.0),
    gain(metal([2650.0, 3480.0, 4720.0, 6100.0], 0.22, 22.0), 0.6),
    place(gain(metal([3100.0, 5250.0], 0.16, 28.0), 0.4), 0.05),
    place(gain(swell(noise(0.6, 5.0, lp=900.0, hp=70.0), 0.09), 1.0), 0.05),
), -11.0, 2.0)
print("  %-16s %5.0f ms" % ("molotov_rompe", dur * 1000))


def hoguera(seconds, cross=0.3):
    """Rumor grave y chispas sueltas. La cola se funde con el principio para que no se corte."""
    n, c = int(SR * (seconds + cross)), int(SR * cross)
    base = [a + 0.35 * b for a, b in zip(
        lowpass([random.uniform(-1, 1) for _ in range(n)], 260.0),
        highpass(lowpass([random.uniform(-1, 1) for _ in range(n)], 2600.0), 900.0))]
    base = [v * (0.75 + 0.25 * math.sin(TAU_ * 3.0 * i / SR)) for i, v in enumerate(base)]
    for _ in range(int(seconds * 13)):
        at, size = random.randrange(n - 900), random.uniform(0.15, 0.7)
        for i in range(800):
            base[at + i] += random.uniform(-1, 1) * size * math.exp(-i / 90.0)
    for i in range(c):
        t = i / c
        base[i] = base[i] * t + base[n - c + i] * (1 - t)
    return base[:n - c]


path, dur = write(os.path.join(os.path.dirname(RELOAD_DIR), "loop"), "fuego", hoguera(3.0), -20.0)
print("  %-16s %5.0f ms" % ("fuego", dur * 1000))

# Lanzallamas: el encendido, que suena una vez por apretada, y el chorro para repetir. Es
# gas a presion: mas soplido y mas grave que una hoguera, sin chispas sueltas.
def chorro(seconds, cross=0.3):
    n, c = int(SR * (seconds + cross)), int(SR * cross)
    base = [1.5 * a + 0.55 * b + 0.16 * d for a, b, d in zip(
        lowpass([random.uniform(-1, 1) for _ in range(n)], 170.0),
        highpass(lowpass([random.uniform(-1, 1) for _ in range(n)], 900.0), 250.0),
        highpass([random.uniform(-1, 1) for _ in range(n)], 2200.0))]
    flap = lowpass([random.uniform(-1, 1) for _ in range(n)], 18.0)
    top = max(abs(v) for v in flap) or 1.0
    base = [v * (0.8 + 0.35 * f / top) for v, f in zip(base, flap)]
    for i in range(c):
        t = i / c
        base[i] = base[i] * t + base[n - c + i] * (1 - t)
    return base[:n - c]


random.seed(9950)
path, dur = write(SHOT_DIR, "lanzallamas_fire", mix(
    gain(metal([1650.0, 2480.0], 0.07, 40.0), 0.4),
    place(gain(swell(noise(0.42, 7.0, lp=1400.0, hp=90.0, curve=0.8), 0.05), 1.0), 0.03),
    place(gain(thunk(85.0, 0.22, 14.0), 0.6), 0.04),
), -13.0, 2.0)
print("  %-16s %5.0f ms" % ("lanzallamas_fire", dur * 1000))
path, dur = write(os.path.join(os.path.dirname(RELOAD_DIR), "loop"), "lanzallamas", chorro(2.6), -17.0)
print("  %-16s %5.0f ms" % ("lanzallamas", dur * 1000))
