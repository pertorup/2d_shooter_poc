"""Dibuja las armas de mano y los cofres, con su relieve.

  python tools/arte/botin.py

El resto del arte sale de Blender; estas piezas son siluetas planas y alcanza con
dibujarlas grandes y promediar. El relieve sale del mismo dibujo: cada pieza tiene un
alto y un borde redondeado, y de esa altura se deriva la normal.
"""
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

K = 8  # cuantas veces mas grande se dibuja
rng = np.random.default_rng(7)


def pieza(w, h, capas, carpeta, nombre, relieve=True):
    """capas: (poligonos, color, alto, bisel, ruido), de atras para adelante, en px."""
    rgb = np.zeros((h * K, w * K, 3), np.float32)
    alfa = np.zeros((h * K, w * K), np.float32)
    alto = np.zeros((h * K, w * K), np.float32)
    grano = Image.fromarray((rng.random((h, w)) * 255).astype(np.uint8)).resize((w * K, h * K), Image.NEAREST)
    grano = np.asarray(grano, np.float32) / 255 - .5
    for polis, color, z, bisel, ruido in capas:
        m = Image.new('L', (w * K, h * K), 0)
        d = ImageDraw.Draw(m)
        for p in polis:
            if p[0] == 'o':
                x, y, r = p[1:]
                d.ellipse([(x - r) * K, (y - r) * K, (x + r) * K, (y + r) * K], fill=255)
            else:
                d.polygon([(x * K, y * K) for x, y in p], fill=255)
        s = np.asarray(m, np.float32) / 255
        b = np.asarray(m.filter(ImageFilter.GaussianBlur(bisel * K)), np.float32) / 255
        domo = np.clip((b - .5) * 2, 0, 1) * s
        base = np.array([int(color[i:i + 2], 16) for i in (1, 3, 5)], np.float32) / 255
        # Luz de arriba, apenas: lo que manda es la del mapa sobre el relieve.
        gy = np.gradient(b, axis=0) * bisel * K
        sombra = (.78 + .22 * domo + np.clip(gy, -.3, .3) * .9)[..., None]
        c = np.clip(base * sombra * (1 + grano[..., None] * ruido), 0, 1)
        rgb = np.where(s[..., None] > .5, c, rgb)
        alto = np.where(s > .5, z + domo * bisel, alto)
        alfa = np.maximum(alfa, s)

    def bajar(a):
        return a.reshape(h, K, w, K, -1).mean((1, 3))

    a = bajar(alfa)
    c = bajar(rgb * alfa[..., None]) / np.maximum(a, 1e-4)
    z = bajar(alto)[..., 0]
    ny, nx = np.gradient(z)
    n = np.dstack([-nx * .8, ny * .8, np.ones_like(z)])
    n = n / np.linalg.norm(n, axis=2, keepdims=True) * .5 + .5
    os.makedirs(carpeta, exist_ok=True)
    for im, suf in ((np.dstack([c, a]), ''), (np.dstack([n, a]), '_n')):
        if suf and not relieve:
            continue
        Image.fromarray((np.clip(im, 0, 1) * 255 + .5).astype(np.uint8)).save(f'{carpeta}/{nombre}{suf}.png')


def caja(x0, y0, x1, y1):
    return [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]


ARMAS = 'resources/arte/personaje'
COFRES = 'resources/arte/refineria/px2'
ACERO, FILO, OSCURO, CUERO = '#7d8894', '#dfe8ee', '#2c3138', '#3a2a22'

# La mano va en (24, 12), igual que en las armas de fuego.
pieza(58, 28, [
    ([[(10, 11), (54, 10), (54, 13.4), (10, 14.4)]], '#7a5231', 1, 1.2, .25),
    ([caja(19, 10.6, 28, 14.2)], CUERO, 1.4, .8, .1),
    ([[(43, 7), (52, 7), (52, 15), (50, 17), (52, 23), (40, 23), (43, 16)]], '#9b2f2a', 2, 1.4, .15),
    ([[(40, 21), (52.4, 21), (54, 26), (47, 27.4), (38, 26)]], FILO, 1.5, 1.2, .08),
], ARMAS, 'w_hacha')

dientes = [[(x, 9.2), (x + 1.6, 7.6), (x + 2, 9.2)] for x in np.arange(33, 57, 3.0)]
dientes += [[(x, 16.8), (x + .4, 18.4), (x + 2, 16.8)] for x in np.arange(33, 57, 3.0)]
pieza(62, 28, [
    (dientes, '#c3cbd2', .5, .5, .1),
    ([[(30, 9), (57, 9), (60.5, 11), (60.5, 15), (57, 17), (30, 17)]], OSCURO, .8, .8, .1),
    ([[(30, 10.6), (56, 10.6), (58.4, 13), (56, 15.4), (30, 15.4)]], '#a7b1ba', 1.2, .8, .1),
    ([[(12, 9), (22, 6), (28, 6), (28, 8.4), (22, 8.6), (15, 11.6), (15, 17), (12, 17)]], OSCURO, 1, 1, .1),
    ([[(16, 10), (33, 8), (35, 11), (35, 18), (32, 21), (17, 21), (14, 18)]], '#d2691e', 2.2, 1.8, .12),
    ([caja(18, 16, 31, 18.4)], '#23272d', 2.6, .6, .1),
    ([('o', 25, 13, 2.6)], '#454c55', 3, .8, .1),
], ARMAS, 'w_motosierra')

pieza(48, 28, [
    ([[(14, 10.4), (27, 10), (27, 14), (14, 14.6)]], CUERO, 1, 1.1, .2),
    ([('o', 17.5, 12.4, .8), ('o', 23, 12.2, .8)], '#c9a86a', 2, .4, 0),
    ([[(26, 7.6), (44, 7), (45, 9), (44.6, 21), (28, 21), (26.4, 18)]], ACERO, 1.4, 1, .14),
    ([[(28, 18.4), (44.7, 18.4), (44.4, 21.6), (28.6, 21.6)]], FILO, 1, .8, .06),
    ([('o', 41.6, 10.2, 1.2)], '#15181c', .4, .4, 0),
], ARMAS, 'w_cuchilla')

pieza(68, 28, [
    ([[(9, 11.6), (28, 10.9), (28, 13.9), (9, 14.8)]], '#1f2430', 1, .9, .15),
    ([[(x, 11.3), (x + 2, 11.2), (x + 3, 14.2), (x + 1, 14.4)] for x in (11, 15, 19, 23)], '#b03a3a', 1.5, .5, .1),
    ([[(29, 11), (48, 10), (60, 8), (66.5, 5.6), (63, 9), (50, 13), (29, 14)]], ACERO, 1.1, .9, .06),
    ([[(29, 12.8), (48, 11.8), (60, 9.4), (66.5, 5.6), (62, 10), (50, 13.4), (29, 14.3)]], FILO, 1, .5, .04),
    ([caja(27.4, 9, 29.6, 16)], '#d0a040', 2.4, .7, .1),
], ARMAS, 'w_katana')


def cofre(y):
    """El cuerpo, con la base en y + 11."""
    return [
        ([caja(1, y, 25, y + 11)], '#5a4632', 1, 1.2, .22),
        ([caja(1, y + 5, 25, y + 5.7)], '#2e241b', .6, .3, 0),
        ([caja(1, y, 4, y + 11), caja(22, y, 25, y + 11), caja(1, y + 9.4, 25, y + 11)], '#59636d', 2, .8, .12),
    ]


pieza(26, 18, cofre(7) + [
    ([[(1, 7.4), (1, 4), (4, 1), (22, 1), (25, 4), (25, 7.4)]], '#6d553b', 1.6, 1.8, .2),
    ([[(1, 7.4), (1, 4), (4, 1), (4.6, 1), (4.6, 7.4)], [(25, 7.4), (25, 4), (22, 1), (21.4, 1), (21.4, 7.4)],
      caja(1, 6.2, 25, 7.6)], '#65707b', 2.4, .8, .12),
    ([caja(11, 5, 15, 10.4)], '#e0a63a', 3, .7, .08),
    ([caja(12.5, 7, 13.5, 9)], '#1c1509', 2, .3, 0),
], COFRES, 'cofre')

pieza(26, 24, [
    ([[(2, 12.6), (1, 4), (3, 1), (23, 1), (25, 4), (24, 12.6)]], '#46525c', 1.4, 1.2, .12),
    ([[(4, 12.6), (3.4, 5), (5, 3), (21, 3), (22.6, 5), (22, 12.6)]], '#2b2018', .6, .8, .2),
    ([caja(2, 11, 24, 14)], '#0e0b08', .2, .4, 0),
] + cofre(13), COFRES, 'cofre_abierto')

# Avisos de recarga (scripts/reload_prompt.gd): van en la interfaz, sin relieve.
BRONCE, PLOMO = '#ffc23d', '#ff9a5a'
pieza(20, 28, [
    ([[(4, 7), (16, 7), (17, 26), (5, 27)]], '#1a1c22', 0, .5, 0),
    ([[(5, 8), (15, 8), (16, 25), (6, 26)]], '#6e7a88', 1, 1.2, .05),
    ([[(7.4, 11), (12.8, 11), (13.6, 22.6), (8.2, 23.2)]], '#1a1c22', 1, .4, 0),
    ([[(8, 12 + i * 3.7), (12.6, 11.8 + i * 3.7), (12.8, 13.8 + i * 3.7), (8.2, 14 + i * 3.7)] for i in range(3)],
     BRONCE, 2, .5, 0),
    ([[(3, 3), (13, 3), (17, 5), (13, 7.4), (3, 7.4)]], '#1a1c22', 1, .4, 0),
    ([[(4, 4), (11, 4), (11, 6.6), (4, 6.6)]], BRONCE, 2, .6, 0),
    ([[(11, 4), (13, 4), (15.6, 5.2), (13, 6.6), (11, 6.6)]], PLOMO, 2, .6, 0),
], ARMAS, 'aviso_cargador', False)

pieza(16, 28, [
    ([caja(2, 2, 14, 26)], '#1a1c22', 0, .5, 0),
    ([caja(3, 3, 13, 19)], '#e2442f', 1, 1.6, .04),
    ([caja(3, 5, 13, 6)], '#ffb0a0', 1, .3, 0),
    ([caja(3, 18.4, 13, 25)], BRONCE, 1.4, 1.4, 0),
], ARMAS, 'aviso_cartucho', False)

pieza(18, 28, [
    ([[(9, .6), (14, 8), (14, 19), (17.4, 26.6), (.6, 26.6), (4, 19), (4, 8)]], '#1a1c22', 0, .5, 0),
    ([[(5, 18), (13, 18), (16, 25.6), (2, 25.6)]], '#6e7a88', 1, .8, 0),
    ([caja(5, 9, 13, 24)], '#7c9a5a', 1.4, 1.4, .05),
    ([[(9, 2), (13, 9), (5, 9)]], '#ff6a3a', 1.6, 1, 0),
    ([caja(5, 12, 13, 13.6)], BRONCE, 2, .4, 0),
], ARMAS, 'aviso_cohete', False)
