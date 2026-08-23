# -*- coding: utf-8 -*-
"""Genera todos los placeholders de audio del juego, en audio/<categoria>/.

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
SHOT_DIR = os.path.join("audio", "shot")
IMPACT_DIR = os.path.join("audio", "impact")
BLAST_DIR = os.path.join("audio", "blast")
STEP_DIR = os.path.join("audio", "step")
LOOP_DIR = os.path.join("audio", "loop")

# Los materiales del escenario. Tienen que ser los mismos que Surface.MATERIALS:
# el impacto y el paso se buscan por nombre de material (audio/impact/metal.wav).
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

def seamless(x, fade):
    """Cierra un loop cruzando su cola con su cabeza.

    POR QUE. Un loop que empalma en crudo hace un click en cada vuelta, y un
    click cada 1,6 segundos es lo mas delatador que hay: se escucha como un
    defecto, no como un motor. Cruzando el final con el principio, el punto de
    empalme deja de existir. El archivo queda mas corto que lo generado, porque
    la cola se consume en el cruce."""
    n = frames(fade)
    assert len(x) > 2 * n
    out = x[:len(x) - n]
    for i in range(n):
        w = i / n
        out[i] = out[i] * w + x[len(x) - n + i] * (1.0 - w)
    return out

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

def write(folder, name, samples, target_db=-14.0, drive=0.0, loop=False):
    if drive > 0.0:
        samples = punch(samples, drive)

    data = to_rms(samples, target_db)
    # Un sonido de un solo golpe se apaga en las puntas para que el corte no haga su
    # propio "pop". Un LOOP no: apagarle las puntas es meterle un bache de silencio
    # en cada vuelta, que es peor que el click que se queria evitar — el empalme ya
    # lo resolvio seamless(), cruzando la cola con la cabeza.
    if not loop:
        data = declick(data)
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
# Disparos
#
# POR QUE UNO POR ARMA, cuando la recarga comparte un solo banco. El tono derivado
# del tamano alcanza para diferenciar mecanismos —un cerrojo grande suena a cerrojo
# grande— pero no para diferenciar disparos: una escopeta no es una pistola en
# grave, es otra cosa (mucho mas cuerpo, mucha mas cola, mucho menos filo). El
# disparo es EL sonido identitario de un arma, asi que lleva archivo propio.
#
# Se llaman <id>_fire.wav porque el banco busca primero el archivo especifico del
# arma y despues el generico (ver WeaponAudio._stream). Un arma nueva sin archivo
# propio caeria en fire.wav, que hoy no existe: no suena, y no rompe nada.
#
# ANATOMIA de un disparo: un transitorio de 2-3 ms muy ancho, un cuerpo de 30-60 ms
# con el golpe grave, y una cola que es el ambiente. Lo que distingue un arma de
# otra es la proporcion entre esas tres cosas.
def shot(low, bright, body_decay, tail_decay, dur, tail_gain):
    return mix(
        gain(noise(0.006, 900.0, hp=1500.0), 1.0),
        gain(noise(0.05, body_decay, lp=bright, hp=120.0), 0.9),
        gain(thunk(low, 0.1, body_decay * 0.7, drop=0.5), 0.9),
        place(gain(noise(dur, tail_decay, lp=1800.0, hp=200.0), tail_gain), 0.02),
    )

SHOTS = {
    # Pistola: la vara. Chasquido corto y limpio, cola breve.
    "pistola_fire": lambda: shot(210.0, 6500.0, 45.0, 22.0, 0.22, 0.28),
    # SMG: mas seca y mas corta que la pistola, y a proposito. Dispara quince veces
    # por segundo: cualquier cola la convierte en un zumbido y cansa en diez
    # segundos. Va tambien mas abajo de nivel por lo mismo — quince disparos suman.
    "smg_fire": lambda: shot(240.0, 7500.0, 60.0, 30.0, 0.16, 0.2),
    # Escopeta: todo cuerpo y cola, sin filo. Es el unico disparo del catalogo que
    # se tiene que sentir en el pecho y no en el oido.
    "escopeta_fire": lambda: shot(110.0, 4800.0, 22.0, 10.0, 0.45, 0.5),
    # Rifle: el mas fuerte y el mas definido. Filo de pistola con el cuerpo de la
    # escopeta y una cola larga: es el sonido que dice "esto llega lejos".
    "rifle_fire": lambda: shot(170.0, 8000.0, 38.0, 16.0, 0.34, 0.38),
    # Lanzacohetes: no es un disparo, es un lanzamiento. No lleva transitorio seco
    # —nada golpea— sino un rugido que crece y un silbido que se va con el cohete.
    "rocket_fire": lambda: mix(
        gain(swell(noise(0.5, 6.0, lp=1600.0, hp=110.0, curve=0.8), 0.035), 1.0),
        gain(thunk(70.0, 0.34, 8.0, drop=0.25), 0.8),
        place(gain(noise(0.42, 5.0, hp=2600.0, curve=0.9), 0.3), 0.03),
    ),
}

SHOT_LEVELS = {
    "pistola_fire": -10.5, "smg_fire": -13.0, "escopeta_fire": -9.5,
    "rifle_fire": -10.0, "rocket_fire": -11.0,
}

SHOT_DRIVE = {
    "pistola_fire": 3.4, "smg_fire": 3.6, "escopeta_fire": 2.8,
    "rifle_fire": 3.6, "rocket_fire": 1.8,
}


# ---------------------------------------------------------------------------
# Impactos de bala contra el escenario
#
# UNO POR MATERIAL, y la diferencia tiene que ser obvia: el impacto es la unica
# forma que tiene el jugador de saber que le pego a algo y a QUE le pego. Si los
# cuatro suenan parecido, el sistema de materiales no existe para el oido.
#
# Un impacto de bala es cortisimo —el proyectil se destruye— asi que aca no hay
# cuerpo largo que buscar como en un disparo: lo que distingue un material es su
# TIMBRE, no su duracion. Concreto es ruido seco y polvo; metal es un anillo
# agudo; madera es un golpe hueco con resonancia baja; goma no suena, absorbe.
IMPACTS = {
    "concreto": lambda: mix(
        gain(noise(0.02, 160.0, hp=900.0), 1.0),
        gain(noise(0.11, 42.0, lp=2600.0, hp=200.0), 0.55),
        gain(thunk(240.0, 0.05, 70.0), 0.3),
    ),
    # Ricochet: el anillo agudo es lo que lo hace inconfundible.
    "metal": lambda: mix(
        gain(noise(0.015, 200.0, hp=2200.0), 0.9),
        gain(metal([2400.0, 3550.0, 4900.0, 6300.0], 0.26, 22.0), 0.85),
        place(gain(metal([1800.0, 2700.0], 0.18, 30.0), 0.3), 0.012),
    ),
    # Hueco: la madera resuena grave y se apaga rapido.
    "madera": lambda: mix(
        gain(noise(0.025, 130.0, lp=5000.0, hp=600.0), 0.85),
        gain(metal([420.0, 640.0, 950.0], 0.16, 34.0), 0.6),
        gain(thunk(170.0, 0.09, 44.0), 0.5),
    ),
    # Absorbe: casi nada de agudos y nada de cola. Es el sonido de "no paso nada",
    # que es exactamente la informacion que tiene que dar un material sigiloso.
    "goma": lambda: mix(
        gain(noise(0.05, 75.0, lp=900.0), 1.0),
        gain(thunk(120.0, 0.06, 80.0, drop=0.55), 0.5),
    ),
}

IMPACT_LEVELS = {"concreto": -14.0, "metal": -13.5, "madera": -14.0, "goma": -17.5}
IMPACT_DRIVE = {"concreto": 3.0, "metal": 3.2, "madera": 3.0, "goma": 2.4}

# ---------------------------------------------------------------------------
# Explosion
#
# El lanzacohetes suena a esto pegue donde pegue: una explosion no consulta de que
# esta hecha la pared. Es el sonido mas grande del juego y el unico con cola larga
# de verdad — 900 ms— porque es lo que le da la escala.
BLASTS = {
    "explosion": lambda: mix(
        gain(noise(0.03, 90.0, hp=800.0), 0.8),
        gain(thunk(58.0, 0.55, 6.5, drop=0.3), 1.0),
        gain(noise(0.35, 11.0, lp=1400.0, hp=90.0), 0.9),
        place(gain(swell(noise(0.9, 4.5, lp=700.0, hp=70.0, curve=0.9), 0.04), 0.45), 0.05),
        place(gain(noise(0.4, 8.0, hp=2200.0, curve=0.9), 0.16), 0.02),
    ),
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

# ---------------------------------------------------------------------------
# Loops
#
# El jetpack es una combustion continua: ruido grave con un temblor lento encima.
# El temblor es lo que lo hace sonar a fuego y no a estatica de radio — un fuego
# nunca es parejo. Se cierra con seamless() para que no haga click en cada vuelta.
def fire_loop(seconds, rumble_hz, hiss):
    n = frames(seconds)
    body = [random.uniform(-1.0, 1.0) for _ in range(n)]
    body = lowpass(body, 1100.0)
    body = highpass(body, 90.0)

    air = [random.uniform(-1.0, 1.0) for _ in range(n)]
    air = highpass(air, 2600.0)

    # Dos temblores a frecuencias que no son multiplo una de la otra: con una sola
    # se escucha el ciclo, con dos el oido no le encuentra el periodo.
    out = []
    for i in range(n):
        t = i / SR
        wobble = (1.0
                  + 0.42 * math.sin(math.tau * rumble_hz * t)
                  + 0.26 * math.sin(math.tau * rumble_hz * 2.7 * t + 1.1))
        out.append(body[i] * wobble + air[i] * hiss * wobble)
    return out

LOOPS = {
    "jetpack": lambda: seamless(fire_loop(1.9, 7.3, 0.22), 0.35),
}

print("recarga:")
for i, (name, recipe) in enumerate(sorted(RECIPES.items())):
    random.seed(1000 + i)  # reproducible
    path, dur = write(RELOAD_DIR, name, recipe(), LEVELS.get(name, -14.0),
                      DRIVE.get(name, 0.0))
    print("  %-14s %5.0f ms  %6d bytes" % (name, dur * 1000, os.path.getsize(path)))

print("disparos:")
for i, (name, recipe) in enumerate(sorted(SHOTS.items())):
    random.seed(2000 + i)
    path, dur = write(SHOT_DIR, name, recipe(), SHOT_LEVELS.get(name, -10.0),
                      SHOT_DRIVE.get(name, 3.2))
    print("  %-14s %5.0f ms  %6d bytes" % (name, dur * 1000, os.path.getsize(path)))

print("impactos:")
for i, name in enumerate(MATERIALS):
    random.seed(3000 + i)
    path, dur = write(IMPACT_DIR, name, IMPACTS[name](),
                      IMPACT_LEVELS[name], IMPACT_DRIVE[name])
    print("  %-14s %5.0f ms  %6d bytes" % (name, dur * 1000, os.path.getsize(path)))

print("explosion:")
for i, (name, recipe) in enumerate(sorted(BLASTS.items())):
    random.seed(4000 + i)
    path, dur = write(BLAST_DIR, name, recipe(), -9.0, 2.2)
    print("  %-14s %5.0f ms  %6d bytes" % (name, dur * 1000, os.path.getsize(path)))

print("pasos:")
for i, name in enumerate(MATERIALS):
    random.seed(5000 + i)
    path, dur = write(STEP_DIR, name, STEPS[name](),
                      STEP_LEVELS[name], STEP_DRIVE[name])
    print("  %-14s %5.0f ms  %6d bytes" % (name, dur * 1000, os.path.getsize(path)))

print("loops:")
for i, (name, recipe) in enumerate(sorted(LOOPS.items())):
    random.seed(6000 + i)
    # -13 y no -18: es un sonido continuo, asi que su energia se compara contra la
    # de un golpe con la duracion a favor, no en contra.
    path, dur = write(LOOP_DIR, name, recipe(), -13.0, loop=True)
    print("  %-14s %5.0f ms  %6d bytes" % (name, dur * 1000, os.path.getsize(path)))
