"""Convierte los renders de Blender en el pixel art del juego.

  python tools/arte/pixelar.py <renders> <pixel> [asset ...]

<pixel> es cuantos px de mundo mide cada pixel del arte (1 o 2). Por asset:
baja la resolucion promediando, endurece el borde, reduce a una paleta corta con
tramado leve y corre el color hacia el hueco transparente, que es lo que evita el
halo negro al filtrar. La normal se promedia y se renormaliza, sin paleta: la luz
tiene que resbalar suave por encima de los pixeles.
"""
import os
import sys

import numpy as np
from PIL import Image, ImageFilter

SS = 3
SRC, PX = sys.argv[1], int(sys.argv[2])
ONLY = set(sys.argv[3:])
OUT = f'resources/arte/refineria/px{PX}'
os.makedirs(OUT, exist_ok=True)
Image.MAX_IMAGE_PIXELS = None

COLORES = {'media': 40, 'media_v2': 40, 'interior_v2': 32, 'lejos1': 10, 'lejos2': 8}
BAYER = np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]) / 16 - .47


def reducir(path):
    a = np.asarray(Image.open(path).convert('RGBA'), np.float32) / 255
    k = SS * PX
    h, w = a.shape[0] // k, a.shape[1] // k
    a = a[:h * k, :w * k]
    al = a[..., 3:]
    c = (a[..., :3] * al).reshape(h, k, w, k, 3).sum((1, 3))
    s = al.reshape(h, k, w, k, 1).sum((1, 3))
    return c / np.maximum(s, 1e-4), s[..., 0] / (k * k)


def sangrar(rgb, mask, n=4):
    """Extiende el color del borde hacia afuera sin tocar el alfa."""
    rgb, m = rgb.copy(), mask.copy()
    for _ in range(n):
        acc, cnt = np.zeros_like(rgb), np.zeros(m.shape, np.float32)
        for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
            mm = np.roll(m, (dy, dx), (0, 1))
            acc += np.roll(rgb, (dy, dx), (0, 1)) * mm[..., None]
            cnt += mm
        new = (~m) & (cnt > 0)
        rgb[new] = acc[new] / cnt[new][:, None]
        m |= new
    return rgb


def guardar(rgb, alpha, name):
    im = np.dstack([np.clip(rgb, 0, 1), alpha.astype(np.float32)])
    Image.fromarray((im * 255 + .5).astype(np.uint8)).save(os.path.join(OUT, name + '.png'), optimize=True)


def personaje(n):
    """Partes del personaje y armas: 1 px, sin paleta ni borde duro.

    El grano grueso lo pone el juego al componer la figura entera (figura.gdshader),
    promediando esto. Horneado aca, cada miembro que rota llevaria su propia grilla
    torcida. Sale en dos capas: `_t` es lo que se tine con el color del jugador.
    """
    rgb, cov = reducir(f'{SRC}/{n}_color.png')
    lum = rgb.mean(2, keepdims=True)
    blur = sum(np.roll(lum, (dy, dx), (0, 1)) for dy in (-1, 0, 1) for dx in (-1, 0, 1)) / 9
    rgb = np.clip(rgb + (lum - blur) * .5, 0, 1)
    mask = cov > .3
    rgb = sangrar(rgb, mask)
    guardar(rgb, cov, n)
    team = reducir(f'{SRC}/{n}_emit.png')[0].mean(2) * cov
    if team.max() > .5:
        gris = np.repeat(rgb.mean(2, keepdims=True), 3, 2)
        guardar(np.clip(gris * 1.12, 0, 1), team, n + '_t')
    nr, _ = reducir(f'{SRC}/{n}_normal.png')
    v = nr * 2 - 1
    v /= np.maximum(np.linalg.norm(v, axis=2, keepdims=True), 1e-4)
    v[~mask] = (0, 0, 1)
    guardar(v * .5 + .5, np.ones_like(mask), n + '_n')


names = sorted({f[:-10] for f in os.listdir(SRC) if f.endswith('_color.png')})
for n in names:
    if ONLY and n not in ONLY:
        continue
    # el jetpack se dibuja suelto y no rota: va con el grano horneado, como el escenario
    if n[:2] in ('p_', 'w_') and n != 'p_jetpack':
        px, dest, PX, OUT = PX, OUT, 1, 'resources/arte/personaje'
        os.makedirs(OUT, exist_ok=True)
        personaje(n)
        PX, OUT = px, dest
        continue
    rgb, cov = reducir(f'{SRC}/{n}_color.png')
    mask = cov > .45
    # un poco de contraste local: a esta escala el volumen se lava al promediar
    lum = rgb.mean(2, keepdims=True)
    blur = sum(np.roll(lum, (dy, dx), (0, 1)) for dy in (-1, 0, 1) for dx in (-1, 0, 1)) / 9
    rgb = np.clip(rgb + (lum - blur) * .55, 0, 1)
    h, w = mask.shape
    d = np.tile(BAYER, (h // 4 + 1, w // 4 + 1))[:h, :w, None] * .028
    col = COLORES.get(n, 22)
    flat = (rgb[mask] * 255).astype(np.uint8)[None]
    step = max(1, flat.shape[1] // 400000)
    pal = Image.fromarray(flat[:, ::step]).quantize(col, Image.Quantize.MEDIANCUT, kmeans=3)
    q = Image.fromarray((np.clip(rgb + d, 0, 1) * 255).astype(np.uint8)).quantize(palette=pal, dither=0)
    rgb = np.asarray(q.convert('RGB'), np.float32) / 255
    guardar(sangrar(rgb, mask), mask, n)
    if os.path.exists(f'{SRC}/{n}_normal.png'):
        nr, _ = reducir(f'{SRC}/{n}_normal.png')
        v = nr * 2 - 1
        v /= np.maximum(np.linalg.norm(v, axis=2, keepdims=True), 1e-4)
        v[~mask] = (0, 0, 1)
        guardar(v * .5 + .5, np.ones_like(mask), n + '_n')
    if os.path.exists(f'{SRC}/{n}_emit.png'):
        e, ec = reducir(f'{SRC}/{n}_emit.png')
        e = e * ec[..., None]
        if e.max() > .1:
            guardar(np.where(e.max(2, keepdims=True) > .12, e, 0), np.ones_like(mask), n + '_e')
            # el resplandor va horneado, a un cuarto de tamano: es una textura
            # mas y no un pase de post-proceso en cada cuadro
            q = Image.fromarray((np.clip(e, 0, 1) * 255).astype(np.uint8))
            pad = 0 if n.startswith(('media', 'interior', 'lejos')) else 96 // PX
            big = Image.new('RGB', (q.width + pad * 2, q.height + pad * 2))
            big.paste(q, (pad, pad))
            g = sum(np.asarray(big.filter(ImageFilter.GaussianBlur(r / PX)), np.float32) * k
                    for r, k in ((4, .9), (12, 1.5), (30, 2.2))) / 255
            g = Image.fromarray((np.clip(g, 0, 1) * 255).astype(np.uint8))
            g.resize((max(1, g.width // 4), max(1, g.height // 4)), Image.Resampling.BOX).save(
                os.path.join(OUT, n + '_g.png'), optimize=True)
    print(n, mask.shape[::-1])
