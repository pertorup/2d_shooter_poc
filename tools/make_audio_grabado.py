# -*- coding: utf-8 -*-
"""Disparos, explosiones e impactos a partir de grabaciones reales, y el jetpack.

    python tools/make_audio_grabado.py <armas> <red_library> <breaking_and_falling>

Necesita numpy, y ffmpeg en el PATH. De donde bajar las grabaciones (CC0, no van
al repositorio porque pesan 200 MB) y que toma usa cada sonido: audio/FUENTES.md.

QUE HACE CON CADA DISPARO. Una grabacion de campo de tiro tal cual no sirve en un
juego: el pico es enorme, dura 40 ms y casi no tiene grave. Se le hace lo que hace
la industria, por capas: la toma seca (el filo), la misma toma a media velocidad y
filtrada (el peso), una sala corta (la cola) y compresion para juntarlas.

Reproducible: con las mismas grabaciones da siempre los mismos archivos.
"""
import os, subprocess, sys, wave
import numpy as np

SR = 44100


# --- herramientas -----------------------------------------------------------

def read(path):
    """Un solo canal y no la suma de los dos: son dos microfonos separados, y
    sumarlos cancela frecuencias."""
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path, "-af", "pan=mono|c0=c0",
         "-ar", str(SR), "-f", "f32le", "-"],
        check=True, stdout=subprocess.PIPE).stdout
    return np.frombuffer(raw, "<f4").astype(np.float64)

def n_of(seconds):
    return int(round(seconds * SR))

def shape(x, curve):
    """Filtra multiplicando el espectro por curve(frecuencias), sin dar la vuelta."""
    n = len(x) * 2
    return np.fft.irfft(np.fft.rfft(x, n) * curve(np.fft.rfftfreq(n, 1 / SR)), n)[:len(x)]

def lp(x, fc, order=2):
    return shape(x, lambda f: 1 / np.sqrt(1 + (f / fc) ** (2 * order)))

def hp(x, fc, order=2):
    return shape(x, lambda f: 1 - 1 / np.sqrt(1 + (f / fc) ** (2 * order)))

def speed(x, factor):
    """Reproducir mas lento: mas grave y mas largo, como un arma mas grande."""
    return np.interp(np.arange(0, len(x) - 1, factor), np.arange(len(x)), x)

def fit(x, dur):
    n = n_of(dur)
    return np.pad(x[:n], (0, max(0, n - len(x))))

def unit(x):
    return x / (np.abs(x).max() or 1.0)

def follow(x, attack, release):
    """Envolvente: sube con attack y baja con release, en segundos."""
    up, down = np.exp(-1 / (attack * SR)), np.exp(-1 / (release * SR))
    out, y = np.empty(len(x)), 0.0
    for i, v in enumerate(np.abs(x).tolist()):
        k = up if v > y else down
        y = v + k * (y - v)
        out[i] = y
    return out

def compress(x, ratio, max_lift_db, release=0.05):
    """Levanta lo que quedo debajo del pico, con tope para no levantar el soplido."""
    env = follow(x, 0.0005, release)
    lift = (env / env.max() + 1e-9) ** (1 / ratio - 1)
    return x * np.minimum(lift, 10 ** (max_lift_db / 20))

def room(x, seconds, bright, rng):
    """Cola de galpon: un ruido que decae, sin el golpe directo."""
    t = np.arange(n_of(seconds)) / SR
    ir = rng.standard_normal(len(t)) * np.exp(-6.9 * t / seconds) * np.minimum(1, t / 0.012)
    ir = hp(lp(ir, bright), 120)
    n = len(x) + len(ir)
    return np.fft.irfft(np.fft.rfft(x, n) * np.fft.rfft(ir, n), n)[:len(x)]

def fade(x, tail, curve=2.0):
    n = min(n_of(tail), len(x))
    x = x.copy()
    x[-n:] *= np.linspace(1, 0, n) ** curve
    head = n_of(0.0004)
    x[:head] *= np.linspace(0, 1, head)
    return x

def a_level(x, window=0.1):
    """El tramo mas fuerte, en dB ponderados A: lo que se percibe como volumen."""
    def curve(f):
        f2 = np.maximum(f, 1.0) ** 2
        return 1.2589 * 12194 ** 2 * f2 ** 2 / (
            (f2 + 20.6 ** 2) * (f2 + 12194 ** 2)
            * np.sqrt((f2 + 107.7 ** 2) * (f2 + 737.9 ** 2)))
    y = shape(x, curve) ** 2
    n = min(n_of(window), len(y))
    c = np.concatenate([[0], np.cumsum(y)])
    return 10 * np.log10((c[n:] - c[:-n]).max() / n + 1e-12)

def saturate(x, drive):
    return unit(np.tanh(drive * unit(x)))

def write(folder, name, x, loudness, peak=0.95):
    """Escribe con el volumen PERCIBIDO pedido, en dBA del tramo mas fuerte.

    Un disparo normalizado por pico no se escucha: es un pico enorme sin nada
    detras. Aca se busca cuanta saturacion hace falta para llegar al volumen pedido
    con el pico fijo. Tambien deja parejas las tomas de una misma arma, que es lo
    que hace que alternarlas suene a variacion y no a volumen que salta."""
    lo, hi = 0.05, 14.0
    for _ in range(18):
        drive = (lo * hi) ** 0.5
        if a_level(saturate(x, drive) * peak) < loudness:
            lo = drive
        else:
            hi = drive
    x = saturate(x, drive) * peak
    x *= min(1.0, 10 ** ((loudness - a_level(x)) / 20))
    os.makedirs(os.path.join("audio", folder), exist_ok=True)
    with wave.open(os.path.join("audio", folder, name + ".wav"), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(np.round(x * 32767).astype("<i2").tobytes())
    print("  %-20s %5.0f ms  %6.1f dB rms  %6.1f dBA  sat %4.1f" % (
        name, 1000 * len(x) / SR, 10 * np.log10((x ** 2).mean()), a_level(x), drive))

def take(x, at, dur):
    """Recorta una toma y la alinea al milisegundo con su ataque: un disparo que
    arranca 20 ms tarde se siente como lag."""
    zone = np.abs(x[n_of(at - 0.03):n_of(at + 0.06)])
    first = int(np.argmax(zone > 0.12 * zone.max()))
    start = max(0, n_of(at - 0.03) + first - n_of(0.0008))
    return unit(x[start:start + n_of(dur)])


# --- disparos ---------------------------------------------------------------
# Las tomas son los segundos donde esta cada disparo en su grabacion.
#   weight  cuanto pesa la capa grave      room   (segundos, brillo, nivel)
#   lift    cuantos dB se levanta lo que viene atras del pico, como mucho
#   ratio   con cuanta fuerza se comprime para levantarlo (2 si no se dice)
SHOTS = {
    "pistola": dict(file="Walther PPQ/X_39P.wav", takes=[1.40, 6.44, 10.66],
        dur=0.42, weight=0.95, weight_fc=330, lift=17, room=(0.34, 3200, 0.42), loudness=-15.5),
    # La toma mas seca de todas: sin compresion y sala dura 15 ms y no se escucha. El
    # tope es la cadencia: a los 66 ms, cuando sale la bala siguiente, ya cayo 12 dB.
    "smg": dict(file="PPSh/P_30P.wav", takes=[0.96, 4.38, 8.24, 11.42],
        dur=0.24, weight=1.30, weight_fc=380, ratio=3.2, lift=20, room=(0.28, 3600, 1.6), loudness=-16.5),
    "escopeta": dict(file="Nova/O_21P.wav", takes=[0.43, 3.46],
        dur=0.75, weight=1.10, weight_fc=240, lift=12, room=(0.60, 2200, 0.42), loudness=-13.5),
    "rifle": dict(file="AK-47/C_28P.wav", takes=[0.61, 3.25, 6.02, 9.15],
        dur=0.60, weight=0.85, weight_fc=280, lift=12, room=(0.46, 3000, 0.36), loudness=-14.5),
}

def shot(source, at, cfg, rng):
    dur = cfg["dur"]
    dry = fit(hp(take(source, at, dur), 45), dur)
    low = fit(unit(lp(speed(take(source, at, dur), 0.5), cfg["weight_fc"])), dur)
    seconds, bright, level = cfg["room"]
    tail = unit(room(dry, seconds, bright, rng))
    # Aire: el chasquido vive arriba de 3 kHz y es lo que corta la mezcla.
    dry = unit(dry + 1.2 * hp(dry, 3000, 1))
    body = compress(dry, cfg.get("ratio", 2.0), cfg["lift"], 0.015) + cfg["weight"] * low + level * tail
    return fade(body, dur * 0.6)


# --- fuego: el lanzamiento y el jetpack -------------------------------------

def roar(n, rng, low=95.0, mid=0.5):
    """Chorro de un cohete.

    Se arma en el espectro y por eso es CIRCULAR: el final empalma con el principio
    sin cruzar nada. La turbulencia tambien es ruido, muy lento, y no un seno: un
    temblor con periodo es lo que hacia sonar artificial al motor anterior."""
    f = np.fft.rfftfreq(n, 1 / SR)
    def colored(curve):
        s = (rng.standard_normal(len(f)) + 1j * rng.standard_normal(len(f))) * curve
        s[0] = 0
        x = np.fft.irfft(s, n)
        return x / x.std()
    g = np.maximum(f, 1.0)
    # Mas empinado abajo que arriba, con el maximo en `low`: asi es un chorro real.
    jet = colored((g / low) ** 1.5 / (1 + (g / low) ** 2.35))
    hiss = colored(np.exp(-0.5 * (np.log(g / 1100.0) / 0.75) ** 2) / np.sqrt(g))
    slow = colored((f > 0) / (1 + (f / 5.0) ** 2))
    fast = colored((f > 0) / (1 + (f / 38.0) ** 3))
    x = jet * np.exp(0.13 * slow + 0.20 * fast) + mid * hiss * np.exp(0.12 * slow + 0.28 * fast)
    # El crepitar de un cohete son frentes de presion: picos hacia un solo lado.
    x = x / x.std()
    x = np.where(x > 0, x * (1 + 0.22 * x), x * 0.9)
    return (x - x.mean()) / x.std()

def ramp(t, attack, decay):
    return np.minimum(1, t / attack) ** 1.4 * np.exp(-np.maximum(0, t - attack) * decay)

def launch(kick, rng):
    """Lanzacohetes: la carga que lo expulsa, y el motor que prende y se va."""
    dur = 1.1
    t = np.arange(n_of(dur)) / SR
    low = fit(unit(lp(speed(kick, 0.42), 420)), dur)
    engine = roar(len(t), rng, 120.0, 0.9) / 4.0 * ramp(t, 0.07, 3.4)
    air = unit(hp(rng.standard_normal(len(t)), 1500)) * ramp(t, 0.03, 5.5)
    return fade(1.0 * low + 1.0 * engine + 0.28 * lp(air, 6500), 0.5)

def ignition(rng):
    """Encendido del jetpack: el fuego que toma, un 'fuump' y no un golpe."""
    dur = 0.38
    t = np.arange(n_of(dur)) / SR
    freq = 58 + 70 * np.exp(-t * 16)
    thump = np.sin(2 * np.pi * np.cumsum(freq) / SR) * ramp(t, 0.012, 13)
    burst = roar(len(t), rng, 170.0, 1.1) / 4.0 * ramp(t, 0.022, 11)
    return fade(0.7 * thump + burst, 0.2)

def shutdown(rng):
    """Apagado: el gas que queda, cada vez mas opaco."""
    dur = 0.55
    t = np.arange(n_of(dur)) / SR
    x = roar(len(t), rng, 130.0, 1.0)
    dark = lp(x, 380)
    k = np.clip(t / 0.28, 0, 1)
    return fade((x * (1 - k) + dark * k) * np.exp(-t * 7.5) * np.minimum(1, t / 0.02), 0.3)


# --- explosiones ------------------------------------------------------------
# Las grabaciones de archivo traen el cuerpo y los escombros, pero el ataque es
# blando. El filo lo pone una escopeta real a media velocidad, y el empujon de abajo
# un tono que cae: es lo que se siente en el pecho y ninguna cinta conserva.
BLASTS = [
    dict(file="R09-53-Huge Explosion.flac", at=0.17, kick=0),
    dict(file="R09-48-Huge Explosion with Wood and Sand Debris.flac", at=1.16, kick=1),
    dict(file="R30-06-Big Crisp Explosions.flac", at=9.78, kick=0),
]

def explosion(source, at, kick, rng):
    dur = 2.4
    t = np.arange(n_of(dur)) / SR
    body = fit(hp(take(source, at, dur), 38), dur)
    # Las cintas son opacas: se les devuelve presencia arriba de 700 Hz.
    body = unit(body + 1.3 * hp(body, 700, 1)) * np.exp(-1.15 * t)
    crack = fit(compress(speed(kick, 0.5), 1.6, 8.0), dur)
    sub = np.sin(2 * np.pi * np.cumsum(34 + 46 * np.exp(-t * 7)) / SR) * ramp(t, 0.008, 5.0)
    tail = unit(room(crack, 1.3, 1400, rng))
    return fade(1.15 * unit(compress(body, 1.4, 6.0, 0.12)) + 0.95 * unit(crack)
                + 0.6 * sub + 0.25 * tail, 1.3)


# --- impactos de bala ---------------------------------------------------------
# No hay grabaciones libres de balas pegando en cada material, asi que se arman con
# golpes reales sobre ese material. Lo que los convierte en bala es el chasquido: los
# primeros milisegundos de un disparo, que es un frente de choque de verdad.
#
#   hits    el material: (archivo, segundo o None si es un golpe suelto)
#   under   el cuerpo grave, y debris lo que salta despues
#   decay   que tan rapido se apaga: largo suena a objeto que cae y no a bala
#   snap    cuanto chasquido; la goma no lleva, porque absorbe
IMPACTS = {
    "concreto": dict(dur=0.34, decay=22, snap=0.9, bright=7000, loudness=-17.0,
        hits=[("rock_hit_01", None), ("rock_breaking_03", None),
              ("rock_falling_08", None), ("rock_falling_04", None)],
        under=[("R27-17-Drop Object on Hard Surface", at) for at in (3.29, 6.69, 12.73, 15.48)],
        under_fc=700, under_gain=0.5,
        debris=["rock_falling_05", "rock_breaking_02", "rock_falling_06", "rock_falling_09"],
        debris_gain=0.35),
    "metal": dict(dur=0.42, decay=4, snap=0.7, bright=9000, loudness=-16.0,
        hits=[("metal_hit_04", None), ("metal_hit_02", None),
              ("metal_hit_06", None), ("metal_hit_03", None)],
        under=[("R16-31-Metal Clank and Ring", at) for at in (0.33, 0.63, 1.05, 1.52)],
        under_fc=6000, under_gain=0.75, debris=None, debris_gain=0.0),
    "madera": dict(dur=0.28, decay=16, snap=0.45, bright=5000, loudness=-17.0,
        hits=[("R27-18-Axe Hits Wood Door", 1.27), ("R27-18-Axe Hits Wood Door", 11.62),
              ("R27-18-Axe Hits Wood Door", 19.81), ("wood_hit_03", None)],
        under=[("wood_hit_01", None), ("wood_hit_03", None),
               ("wood_hit_01", None), ("wood_hit_02", None)],
        under_fc=900, under_gain=0.6,
        debris=["wood_breaking_01", "wood_breaking_04", "wood_breaking_02", "wood_breaking_03"],
        debris_gain=0.28),
    "goma": dict(dur=0.15, decay=18, snap=0.0, bright=900, loudness=-24.5,
        hits=[("R28-56-Sand Bags Dropped onto Wood Floor", at) for at in (7.73, 8.03, 8.25, 10.95)],
        under=None, under_fc=0, under_gain=0.0, debris=None, debris_gain=0.0),
}

# El silbido de un rebote, sin el disparo que la grabacion trae adelante.
RICOCHET_FILE = "R18-10-Classic Western Ricochets"
RICOCHETS = [0.78, 7.36, 15.72, 19.55, 23.24, 25.42]

def strike(x, at, dur):
    if at is None:
        x = np.concatenate([np.zeros(n_of(0.05)), x])
        at = np.abs(x).argmax() / SR
    return fit(take(x, at, dur), dur)

def impact(i, cfg, load, snap):
    dur = cfg["dur"]
    t = np.arange(n_of(dur)) / SR
    name, at = cfg["hits"][i]
    x = unit(lp(compress(strike(load(name), at, dur), 1.8, 10.0, 0.012), cfg["bright"]))
    if cfg["under"]:
        name, at = cfg["under"][i]
        x = x + cfg["under_gain"] * unit(lp(strike(load(name), at, dur), cfg["under_fc"]))
    x = x * np.exp(-cfg["decay"] * t)
    if cfg["debris"]:
        late = fit(np.concatenate([np.zeros(n_of(0.025)), load(cfg["debris"][i])]), dur)
        x = x + cfg["debris_gain"] * unit(compress(late, 2.0, 12.0)) * np.exp(-5 * t)
    return fade(x + cfg["snap"] * fit(snap, dur), dur * 0.6)

def ricochet(source, at):
    """Un poco acelerado: la cinta es opaca, y mas agudo se despega del golpe."""
    x = speed(hp(source[n_of(at):n_of(at + 1.0)], 650), 1.3)
    x *= np.minimum(1, np.arange(len(x)) / n_of(0.03))
    return fade(unit(x), 0.5)


def suffix(i):
    """La primera toma lleva el nombre pelado y las demas _2, _3... (ver WeaponAudio)."""
    return "" if i == 0 else "_%d" % (i + 1)

def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    guns, blasts, breaking = sys.argv[1:]

    print("disparos:")
    for k, (name, cfg) in enumerate(SHOTS.items()):
        source = read(os.path.join(guns, cfg["file"]))
        for i, at in enumerate(cfg["takes"]):
            rng = np.random.default_rng(100 * k + i)
            write("shot", "%s_fire%s" % (name, suffix(i)), shot(source, at, cfg, rng),
                  cfg["loudness"])

    nova = read(os.path.join(guns, SHOTS["escopeta"]["file"]))
    kicks = [take(nova, at, 0.9) for at in SHOTS["escopeta"]["takes"]]
    for i, kick in enumerate(kicks):
        write("shot", "rocket_fire" + suffix(i),
              launch(kick, np.random.default_rng(900 + i)), -14.5)

    print("explosiones:")
    for i, b in enumerate(BLASTS):
        write("blast", "explosion" + suffix(i), explosion(
            read(os.path.join(blasts, b["file"])), b["at"], kicks[b["kick"]],
            np.random.default_rng(700 + i)), -10.5)

    print("impactos:")
    bank = {}
    def load(name):
        if name not in bank:
            bank[name] = read(os.path.join(blasts, name + ".flac") if name.startswith("R")
                              else os.path.join(breaking, "bfh1_%s.ogg" % name))
        return bank[name]
    ak = read(os.path.join(guns, SHOTS["rifle"]["file"]))
    for name, cfg in IMPACTS.items():
        for i in range(len(cfg["hits"])):
            snap = fade(unit(hp(take(ak, SHOTS["rifle"]["takes"][i], 0.012), 1200)), 0.010)
            write("impact", name + suffix(i), impact(i, cfg, load, snap), cfg["loudness"])
    for i, at in enumerate(RICOCHETS):
        write("impact", "metal_rebote" + suffix(i), ricochet(load(RICOCHET_FILE), at), -21.0, 0.6)

    print("jetpack:")
    rng = np.random.default_rng(42)
    write("loop", "jetpack", roar(n_of(6.0), rng, 95.0, 0.55), -15.0)
    write("loop", "jetpack_start", ignition(rng), -15.0)
    write("loop", "jetpack_stop", shutdown(rng), -19.0)

if __name__ == "__main__":
    main()
