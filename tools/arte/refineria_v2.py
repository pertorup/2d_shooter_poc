"""Las estructuras de la Refineria nueva. Lo ejecuta render_refineria.py: ver ahi.

`media_v2` es lo que sostiene al mapa y se ve al aire libre; `interior_v2`, las paredes y
las maquinas de lo techado, que el juego dibuja encima. Las dos leen los bloques de
refineria_v2.tscn: si se mueve una plataforma en el editor, se vuelven a correr.

En los interiores no hay nada que alumbre: son para esconderse. Apenas testigos de tablero.
"""
G2, W2 = 1140, 4000
V2 = 'scenes/levels/refineria_v2.tscn'

# Plataforma -> hasta donde bajan sus patas. El resto de lo alto cuelga del puente grua.
PATAS = {'T1': G2, 'T2': G2, 'T3': G2, 'T4': G2, 'Puente': G2, 'BalconIzq': G2, 'BalconDer': G2, 'P1': G2,
         'P2': G2, 'Pasarela': G2, 'B1': 800, 'B2': 800, 'E1': 800}
CUELGAN = ('AltaIzq', 'AltaDer', 'ColganteA', 'ColganteB', 'ColganteC', 'GruaIzq', 'GruaDer', 'B3', 'E2', 'CabinaTecho')


def interiores():
    t = open(V2, encoding='utf8').read()
    r = []
    for b in re.split(r'\n(?=\[node)', t):
        if 'parent="Interiores"' in b:
            v = {k: float(q) for k, q in re.findall(r'offset_(\w+) = ([-\d.]+)', b)}
            r.append((v['left'], v['top'], v['right'] - v['left'], v['bottom'] - v['top']))
    return r


def tablero(x, y, w, h, depth, mat='verde'):
    box(x, y, w, h, 16, mat, depth, bevel=2)
    box(x + 5, y + 6, w - 10, h * .32, 2, 'acero2', depth - 1)
    for k in range(int((w - 14) // 12)):
        ball(x + 11 + k * 12, y + 6 + h * .16, 2.3, ('e_roja', 'e_calida', 'e_cian')[k % 3], depth - 2)
    for k in range(int(h * .45 // 7)):
        box(x + 7, y + h * .48 + k * 7, w - 14, 3, 2, 'negro', depth - 1)


def cable(x0, y0, x1, y1, sag, depth=90):
    prev = None
    for i in range(25):
        t = i / 24
        p = (x0 + (x1 - x0) * t, y0 + (y1 - y0) * t + sag * 4 * t * (1 - t), depth)
        if prev:
            tube(prev, p, 1.3, 'negro', 6)
        prev = p


def a_media_v2():
    P = {n: (x, y, w, h) for n, x, y, w, h in level(V2)}

    for n, base in PATAS.items():
        x, y, pw, ph = P[n]
        w = 24
        lados = (x + 34, x + pw - 34) if pw > 150 else (x + pw / 2,)
        if n == 'T3':
            lados = (x + pw - 34,)      # la otra punta se apoya en la pared
        truss(x + 8, x + pw - 8, y + ph + 3, 20, 'viga', 36)
        for sx in lados:
            lattice(sx, y + ph, base, w, 'viga', 40)
            box(sx - w * .9, base - 10, w * 1.8, 10, 40, 'hormigon2' if base == G2 else 'acero2', 30, bevel=2)

    for n in CUELGAN:
        x, y, pw, ph = P[n]
        truss(x + 8, x + pw - 8, y + ph + 2, 18, 'viga', 36, 3.4)
        for sx in (x + 18, x + pw - 18):
            tube((sx, y + ph, 44), (sx, 74, 44), 2.2, 'acero', 8)
            box(sx - 6, y - 12, 12, 16, 8, 'acero2', 40)
            box(sx - 8, 66, 16, 14, 14, 'amarillo', 38)
    # la carga cuelga de un balancin, y el contenedor de arriba pisa con patas
    x, y, pw, ph = P['Carga']
    cx = x + pw / 2
    box(cx - 60, y - 150, 120, 10, 14, 'amarillo', 38, bevel=2)
    for s in (-1, 1):
        tube((cx + s * 54, y - 142, 44), (x + pw / 2 + s * (pw / 2 - 12), y, 44), 1.8, 'acero', 8)
        tube((cx + s * 12, y - 150, 44), (cx + s * 12, 74, 44), 1.6, 'acero', 8)
    box(cx - 34, 62, 68, 26, 26, 'amarillo', 32, bevel=2)
    x, y, pw, ph = P['ContenedorC']
    for sx in (x + 22, x + pw - 22):
        box(sx - 8, y + ph, 16, 1020 - y - ph, 20, 'viga', 20)
        box(sx - 14, 1013, 28, 7, 26, 'acero2', 16)

    # puente grua de punta a punta
    truss(0, W2, 26, 46, 'viga', 34, 6)
    for x in (30, 540, 1140, 1840, 2440, 3130, 3950):
        lattice(x, 72, G2, 34, 'acero2', 170, 5)

    # lo grande, donde el mapa deja cielo
    tank(300, 330, 770, G2, 350, 'crema')
    tower(690, 96, 610, G2, 330, 'acero')
    tower(1020, 130, 520, G2, 300, 'verde')
    tower(1300, 90, 430, G2, 340, 'acero')
    tower(1745, 150, 560, G2, 300, 'crema')
    tank(2110, 200, 700, G2, 340, 'oxido')
    tower(2390, 120, 540, G2, 300, 'verde')
    tank(2880, 300, 640, G2, 350, 'acero')
    tower(3170, 110, 560, G2, 310, 'crema')
    sphere_tank(3370, 930, 118, 340)
    tower(3780, 130, 470, G2, 320, 'acero')
    tower(3925, 70, 700, G2, 340, 'oxido')

    # canos: el rack de abajo y los que trepan
    for i, (y, r, m) in enumerate(((1046, 9, 'oxido'), (1068, 7, 'verde'), (1088, 11, 'acero'))):
        pipe([(0, y), (W2, y)], r, m, depth=110 + i * 6)
    for x in range(60, W2, 210):
        box(x, 1030, 9, G2 - 1030, 20, 'acero2', 100)
        box(x - 12, 1100, 33, 5, 30, 'acero2', 96)
    for ruta, r, m in (
            ([(500, 1046, 104), (500, 730, 104), (330, 730, 104), (330, 775, 104)], 9, 'oxido'),
            ([(905, 1068, 100), (905, 640, 100), (1020, 640, 100)], 7, 'verde'),
            ([(1230, 1046, 104), (1230, 560, 104), (1300, 560, 104)], 9, 'oxido'),
            ([(1700, 790, 100), (1700, 590, 100), (2160, 590, 100), (2160, 790, 100)], 8, 'acero'),
            ([(2300, 1068, 100), (2300, 560, 100), (2560, 560, 100), (2560, 1010, 100)], 7, 'verde'),
            ([(3090, 1046, 104), (3090, 600, 104), (3450, 600, 104), (3450, 1046, 104)], 9, 'oxido'),
            ([(3890, 1088, 104), (3890, 560, 104), (3760, 560, 104)], 8, 'verde')):
        pipe(ruta, r, m)
    for x, y in ((500, 900), (905, 760), (1230, 700), (1700, 690), (2160, 700), (2300, 660), (2560, 700), (3090, 670),
                 (3450, 720), (3890, 720), (1160, 1068), (3300, 1046)):
        valve(x, y, 82)
    for x, y in ((500, 830), (1230, 630), (2300, 830), (3450, 860), (3890, 900)):
        gauge(x + 16, y, 88)
        tube((x, y, 100), (x + 16, y, 94), 1.6, 'acero2', 8)

    for x in (120, 2470, 3300, 3900):
        tablero(x, 1062, 54, 78, 60)
    for x, m in ((420, 'acero'), (448, 'oxido'), (1120, 'verde'), (3410, 'acero')):
        tube((x, G2, 60), (x, G2 - 36, 60), 13, m, 24)
        for k in (0, 12, 24, 35):
            tube((x, G2 - k, 60), (x, G2 - k - 1.6, 60), 13.8, m, 24)
    for a in ((40, 470, 540, 300, 60), (1140, 260, 1840, 210, 90), (2440, 250, 3130, 330, 110), (3300, 300, 3950, 420, 90)):
        cable(*a)
    for x in range(0, W2, 100):
        box(x + 1, 1010, 98, 130, 10, 'hormigon2', 520, bevel=2)
    shoot('media_v2', 0, 0, W2, 1200, 40, 2.0)


def bomba(x, y, s=1, mat='verde'):
    """Motor y voluta sobre su base; y es el piso."""
    box(x, y - 9, 128, 9, 24, 'hormigon', 4, bevel=1.5)
    tube((x + 14, y - 32, 16), (x + 66, y - 32, 16), 19, mat, 28)
    for k in range(6):
        tube((x + 18 + k * 8, y - 32, 16), (x + 20 + k * 8, y - 32, 16), 20.5, 'acero2', 28)
    tube((x + 66, y - 32, 16), (x + 84, y - 32, 16), 5, 'acero', 14)
    tube((x + 100, y - 34, 4), (x + 100, y - 34, 26), 23, 'acero', 32)
    tube((x + 100, y - 34, 2), (x + 100, y - 34, 5), 9, 'acero2', 20)
    pipe([(x + 100, y - 56, 16), (x + 100, y - 104, 16)], 8, 'oxido')


def pared(x, y, w, h, mat='acero2'):
    """Pared de paneles con montantes, zocalo y una cornisa bajo el techo."""
    box(x, y, w, h, 4, 'negro', 42, bevel=0)      # sin esto se ve el cielo entre panel y panel
    q = 0
    while q < w - 1:
        a = min(92, w - q)
        z = 0
        while z < h - 1:
            b = min(73, h - z)
            box(x + q + .8, y + z + .8, a - 1.6, b - 1.6, 6, mat, 34, bevel=1.4)
            z += 73
        q += 92
    q = 92
    while q < w - 10:
        box(x + q - 4, y, 8, h, 6, 'acero', 29, bevel=1)
        q += 184
    box(x, y + h - 12, w, 12, 5, 'hormigon2', 29, bevel=1)
    box(x, y, w, 7, 6, 'acero', 28, bevel=1)


def ventana(x, y, w, h):
    box(x - 4, y - 4, w + 8, h + 8, 5, 'acero', 29, bevel=1.5)
    box(x, y, w, h, 3, 'negro', 27.5)
    for k in range(1, int(w // 26)):
        box(x + k * w / int(w // 26) - 1.2, y, 2.4, h, 3, 'acero2', 26)
    box(x, y + h * .5 - 1, w, 2, 3, 'acero2', 26)


def a_interior_v2():
    valvulas, bombas, hueco, torre, cabina = interiores()

    x, y, w, h = valvulas
    pared(x, y, w, h, 'hormigon2')
    for k, (yy, m) in enumerate(((y + 34, 'oxido'), (y + 62, 'verde'))):
        pipe([(x, yy, 18), (x + w, yy, 18)], 8 - k * 2, m)
    for i, xx in enumerate((50, 122, 194, 252)):
        pipe([(x + xx, y + 34 + (i % 2) * 28, 18), (x + xx, y + h, 18)], 6, ('oxido', 'verde')[i % 2])
        valve(x + xx, y + 92, 6, 12, 'rojo' if i % 2 else 'amarillo')
    gauge(x + 88, y + 86, 20)
    gauge(x + 160, y + 86, 20)

    x, y, w, h = bombas
    pared(x, y, w, h)
    # planta alta: tableros y ventanas que dan a la nada
    for xx in (40, 330, 700, 836):
        ventana(x + xx, y + 34, 78, 40)
    for xx, m in ((150, 'verde'), (214, 'acero'), (470, 'verde')):
        tablero(x + xx, y + 68, 56, 78, 12, m)
    pipe([(x, y + 20, 18), (x + w, y + 20, 18)], 7, 'oxido')
    pipe([(x + 600, y + 20, 18), (x + 600, y + 146, 18)], 7, 'oxido')
    valve(x + 600, y + 90, 6, 12)
    # planta baja: la fila de bombas y su colector
    base = y + h
    pipe([(x, base - 104, 20), (x + w, base - 104, 20)], 10, 'acero')
    for xx, m in ((150, 'verde'), (440, 'crema'), (590, 'verde'), (720, 'crema')):
        bomba(x + xx, base, mat=m)
    pipe([(x, base - 128, 16), (x + w, base - 128, 16)], 5, 'verde')
    for xx in (250, 540, 690, 820):
        valve(x + xx, base - 84, 4, 9)

    x, y, w, h = hueco
    pared(x, y, w, h, 'acero2')
    for k in (0, 1):            # las puertas de un tercer contenedor, al fondo
        box(x + 8 + k * 63, y + 10, 61, h - 14, 4, 'crema', 24, bevel=1.5)
        for t in (18, 42):
            tube((x + 8 + k * 63 + t, y + 14, 21), (x + 8 + k * 63 + t, y + h - 8, 21), 1.7, 'acero', 8)
            box(x + 4 + k * 63 + t, y + 62, 10, 5, 3, 'amarillo', 20)

    x, y, w, h = torre
    pared(x, y, w, h)
    for xx in (30, 130, 230):
        ventana(x + xx, y + 26, 78, 46)
    # consola con pantallas apagadas
    box(x + 104, y + 108, 190, 38, 18, 'acero', 12, bevel=2)
    for k in range(4):
        box(x + 112 + k * 45, y + 84, 38, 25, 6, 'acero2', 16, bevel=1.5)
        box(x + 115 + k * 45, y + 87, 32, 18, 2, 'negro', 15)
        ball(x + 118 + k * 45, y + 116, 1.8, ('e_cian', 'e_calida')[k % 2], 11)
    base = y + h
    for xx, m in ((20, 'acero'), (72, 'verde'), (250, 'acero')):
        tablero(x + xx, base - 92, 48, 92, 12, m)
    pipe([(x, base - 116, 18), (x + w, base - 116, 18)], 6, 'verde')
    pipe([(x + 180, base - 116, 18), (x + 180, base, 18)], 6, 'verde')
    valve(x + 180, base - 60, 6, 11)

    x, y, w, h = cabina
    pared(x, y, w, h)
    ventana(x + 16, y + 20, w - 32, 50)
    box(x + 24, y + h - 42, 74, 42, 16, 'amarillo', 12, bevel=2)
    box(x + 30, y + h - 37, 62, 10, 2, 'negro', 11)
    for k in range(4):
        ball(x + 38 + k * 14, y + h - 32, 1.9, ('e_roja', 'e_calida', 'e_cian', 'e_calida')[k], 10)
    for k in (0, 1):
        tube((x + 48 + k * 24, y + h - 42, 18), (x + 44 + k * 26, y + h - 60, 18), 1.4, 'acero', 8)
        ball(x + 44 + k * 26, y + h - 61, 3, 'negro', 18)
    shoot('interior_v2', 0, 0, W2, 1200, 40, 1.7)


def a_contenedor(mat):
    """Chapa acanalada, para repetir."""
    box(0, 0, 128, 128, 4, mat, 8, bevel=0)
    for i in range(8):
        box(i * 16 + 2, 0, 9, 128, 6, mat, 2, bevel=2)
    shoot('fill_' + mat, 0, 0, 128, 128)


V2_ASSETS = {
    'media_v2': a_media_v2, 'interior_v2': a_interior_v2,
    'fill_azul': lambda: a_contenedor('azul'), 'fill_verde': lambda: a_contenedor('verde'),
    'fill_ocre': lambda: a_contenedor('ocre'),
}
