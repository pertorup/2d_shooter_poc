"""Texturas placeholder tileables para las piezas del escenario.

Grises a proposito: el color se lo pone el material de la pieza (Surface.tinted),
asi que una sola imagen sirve para concreto, metal, madera y goma. Cuando lleguen
las definitivas se reemplaza el .png y nada mas.

Tileables sin costura: el patron se repite con modulo del tamano del tile.
"""
import os
import random

from PIL import Image, ImageDraw, ImageFilter

SIZE = 128
OUT = 'resources/textures'
os.makedirs(OUT, exist_ok=True)


def noise(img, amount, seed):
    rnd = random.Random(seed)
    px = img.load()
    for y in range(img.height):
        for x in range(img.width):
            v = px[x, y] + rnd.randint(-amount, amount)
            px[x, y] = max(0, min(255, v))
    return img


def ladrillo():
    """Pared: hiladas trabadas. Dos filas por tile para que trabe al repetir."""
    img = Image.new('L', (SIZE, SIZE), 150)
    d = ImageDraw.Draw(img)
    rows, cols = 4, 2
    h = SIZE // rows
    w = SIZE // cols
    for r in range(rows):
        offset = 0 if r % 2 == 0 else w // 2
        for c in range(cols + 1):
            x = c * w + offset - w
            box = (x + 3, r * h + 3, x + w - 3, r * h + h - 3)
            d.rectangle(box, fill=175)
            # Junta de arriba mas clara: da relieve sin necesitar normal map.
            d.line((box[0], box[1], box[2], box[1]), fill=200)
    return noise(img, 12, 1)


def chapa():
    """Piso metalico: placa remachada."""
    img = Image.new('L', (SIZE, SIZE), 160)
    d = ImageDraw.Draw(img)
    d.rectangle((2, 2, SIZE - 3, SIZE - 3), outline=190, width=2)
    for x, y in ((10, 10), (SIZE - 11, 10), (10, SIZE - 11), (SIZE - 11, SIZE - 11)):
        d.ellipse((x - 4, y - 4, x + 4, y + 4), fill=205)
        d.ellipse((x - 2, y - 2, x + 2, y + 2), fill=140)
    # Estrias diagonales, con modulo para que corten parejo en el borde.
    for i in range(0, SIZE * 2, 16):
        d.line((i - SIZE, SIZE, i, 0), fill=150, width=3)
    return noise(img, 8, 2)


def tablon():
    """Madera: tablas horizontales con veta."""
    img = Image.new('L', (SIZE, SIZE), 155)
    d = ImageDraw.Draw(img)
    planks = 4
    h = SIZE // planks
    rnd = random.Random(3)
    for i in range(planks):
        top = i * h
        d.rectangle((0, top + 2, SIZE - 1, top + h - 2), fill=rnd.randint(165, 185))
        for _ in range(6):
            y = rnd.randint(top + 4, top + h - 4)
            d.line((0, y, SIZE, y), fill=rnd.randint(140, 160))
    return noise(img, 10, 3)


def liso():
    """Concreto: casi plano. Es el que no llama la atencion."""
    img = Image.new('L', (SIZE, SIZE), 168)
    img = noise(img, 14, 4).filter(ImageFilter.GaussianBlur(0.6))
    return img


for name, fn in (('pared_ladrillo', ladrillo), ('piso_chapa', chapa),
                 ('madera_tablon', tablon), ('concreto_liso', liso)):
    path = os.path.join(OUT, name + '.png')
    fn().convert('L').save(path)
    print('escrita', path)
