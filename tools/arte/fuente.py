"""Genera la tipografia del juego: letras de 5x7 pixeles, como un estarcido.

  python tools/arte/fuente.py

Escribe dos TTF en resources/fuentes: normal y gruesa. Se dibuja aca y no se baja una
porque tiene que caer en la misma grilla que el resto del arte: a tamano 20 cada
pixel de la letra mide 2, igual que los del escenario. Usarla en multiplos de 10.
Las minusculas repiten las mayusculas.
"""
import struct

G = r'''
A 01110 10001 10001 11111 10001 10001 10001
B 11110 10001 10001 11110 10001 10001 11110
C 01111 10000 10000 10000 10000 10000 01111
D 11110 10001 10001 10001 10001 10001 11110
E 11111 10000 10000 11110 10000 10000 11111
F 11111 10000 10000 11110 10000 10000 10000
G 01111 10000 10000 10011 10001 10001 01111
H 10001 10001 10001 11111 10001 10001 10001
I 111 010 010 010 010 010 111
J 00111 00001 00001 00001 00001 10001 01110
K 10001 10010 10100 11000 10100 10010 10001
L 10000 10000 10000 10000 10000 10000 11111
M 1000001 1100011 1010101 1001001 1000001 1000001 1000001
N 10001 11001 10101 10101 10011 10001 10001
O 01110 10001 10001 10001 10001 10001 01110
P 11110 10001 10001 11110 10000 10000 10000
Q 01110 10001 10001 10001 10101 10010 01101
R 11110 10001 10001 11110 10100 10010 10001
S 01111 10000 10000 01110 00001 00001 11110
T 11111 00100 00100 00100 00100 00100 00100
U 10001 10001 10001 10001 10001 10001 01110
V 10001 10001 10001 10001 10001 01010 00100
W 1000001 1000001 1000001 1001001 1010101 1100011 1000001
X 10001 10001 01010 00100 01010 10001 10001
Y 10001 10001 01010 00100 00100 00100 00100
Z 11111 00001 00010 00100 01000 10000 11111
0 01110 10001 10011 10101 11001 10001 01110
1 00100 01100 00100 00100 00100 00100 01110
2 01110 10001 00001 00110 01000 10000 11111
3 11110 00001 00001 01110 00001 00001 11110
4 00010 00110 01010 10010 11111 00010 00010
5 11111 10000 11110 00001 00001 10001 01110
6 01110 10000 10000 11110 10001 10001 01110
7 11111 00001 00010 00100 01000 01000 01000
8 01110 10001 10001 01110 10001 10001 01110
9 01110 10001 10001 01111 00001 00001 01110
. 0 0 0 0 0 0 1
, 00 00 00 00 00 01 10
: 0 0 1 0 0 1 0
; 00 00 01 00 00 01 10
! 1 1 1 1 1 0 1
\u00a1 1 0 1 1 1 1 1
? 01110 10001 00001 00110 00100 00000 00100
\u00bf 00100 00000 00100 01100 10000 10001 01110
- 000 000 000 111 000 000 000
_ 00000 00000 00000 00000 00000 00000 11111
\u2014 00000 00000 00000 11111 00000 00000 00000
+ 00000 00100 00100 11111 00100 00100 00000
/ 00001 00001 00010 00100 01000 10000 10000
\x5c 10000 10000 01000 00100 00010 00001 00001
% 11001 11001 00010 00100 01000 10011 10011
( 01 10 10 10 10 10 01
) 10 01 01 01 01 01 10
[ 11 10 10 10 10 10 11
] 11 01 01 01 01 01 11
' 1 1 0 0 0 0 0
" 101 101 000 000 000 000 000
# 01010 01010 11111 01010 11111 01010 01010
* 00000 10101 01110 11111 01110 10101 00000
= 0000 0000 1111 0000 1111 0000 0000
< 0001 0010 0100 1000 0100 0010 0001
> 1000 0100 0010 0001 0010 0100 1000
| 1 1 1 1 1 1 1
\u00b0 010 101 010 000 000 000 000
\u00b7 0 0 0 1 0 0 0
\u25a0 11111 11111 11111 11111 11111 11111 00000
\u221e 0000000 0110110 1001001 1001001 0110110 0000000 0000000
\u2192 00000 00100 00010 11111 00010 00100 00000
'''
ACENTOS = {'\u00c1': 'A', '\u00c9': 'E', '\u00cd': 'I', '\u00d3': 'O', '\u00da': 'U', '\u00d1': 'N', '\u00dc': 'U'}
U = 100


def leer():
    g = {}
    for l in G.encode('ascii', 'backslashreplace').decode('unicode_escape').strip().split('\n'):
        p = l.split(' ')
        g[p[0]] = [[int(c) for c in r] for r in p[1:]]
    for a, b in ACENTOS.items():
        w = len(g[b][0])
        t = [[0] * w, [0] * w]
        c = w // 2
        if a == '\u00d1':
            t[0] = [0, 1, 1, 1, 0]
        elif a == '\u00dc':
            t[0] = [0, 1, 0, 1, 0]
        else:
            # En diagonal: un solo pixel se leia como un punto y no como tilde.
            t[0][min(c + 1, w - 1)] = 1
            t[1][c] = 1
        # Un renglon libre entre la tilde y la letra, menos en la enie, que ya entra.
        g[a] = t + ([[0] * w] if a not in '\u00d1\u00dc' else []) + g[b]
    return g


def engordar(m):
    return [[1 if (x < len(r) and r[x]) or (x > 0 and r[x - 1]) else 0 for x in range(len(r) + 1)] for r in m]


def contornos(m):
    """Un rectangulo por tira horizontal: sin huecos entre pixeles vecinos."""
    out = []
    for i, r in enumerate(m):
        y = (len(m) - 1 - i) * U
        x = 0
        while x < len(r):
            if r[x]:
                a = x
                while x < len(r) and r[x]:
                    x += 1
                out.append([(a * U, y), (a * U, y + U), (x * U, y + U), (x * U, y)])
            x += 1
    return out


def glyf(m):
    cs = contornos(m)
    if not cs:
        return b''
    pts = [p for c in cs for p in c]
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    d = struct.pack('>hhhhh', len(cs), min(xs), min(ys), max(xs), max(ys))
    d += b''.join(struct.pack('>H', i * 4 + 3) for i in range(len(cs))) + struct.pack('>H', 0)
    d += b'\x01' * len(pts)
    for k in (0, 1):
        last = 0
        for p in pts:
            d += struct.pack('>h', p[k] - last)
            last = p[k]
    return d + b'\0' * (-len(d) % 4)


def escribir(path, nombre, gruesa):
    g = {k: engordar(m) if gruesa else m for k, m in leer().items()}
    orden = sorted(g)
    caja = [[1] * 5] * 7
    datos = [glyf(caja), b''] + [glyf(g[k]) for k in orden]
    anchos = [600, 300 if not gruesa else 400] + [(len(g[k][0]) + 1) * U for k in orden]
    mapa = {32: 1, 160: 1}
    for i, k in enumerate(orden):
        mapa[ord(k)] = i + 2
        if k.lower() != k:
            mapa[ord(k.lower())] = i + 2
    loca, pos = [0], 0
    for d in datos:
        pos += len(d)
        loca.append(pos)
    n = len(datos)
    cod = sorted(mapa)
    sc = len(cod) + 1
    pot = 1
    while pot * 2 <= sc:
        pot *= 2
    fin = cod + [0xFFFF]
    delta = [(mapa[c] - c) & 0xFFFF for c in cod] + [1]
    sub = struct.pack('>HHHH', sc * 2, pot * 2, pot.bit_length() - 1, sc * 2 - pot * 2)
    sub += struct.pack(f'>{sc}H', *fin) + b'\0\0' + struct.pack(f'>{sc}H', *fin)
    sub += struct.pack(f'>{sc}H', *delta) + b'\0\0' * sc
    cmap = struct.pack('>HHHHI', 0, 1, 3, 1, 12) + struct.pack('>HHH', 4, len(sub) + 6, 0) + sub
    txt = {1: nombre, 2: 'Regular', 4: nombre, 6: nombre.replace(' ', '')}
    rec, cad = b'', b''
    for i, s in txt.items():
        e = s.encode('utf-16-be')
        rec += struct.pack('>HHHHHH', 3, 1, 0x409, i, len(e), len(cad))
        cad += e
    ALTO, BAJO = 900, 200
    os2 = struct.pack('>HhHHHhhhhhhhhhhh', 4, 600, 700 if gruesa else 400, 5, 0, 500, 500, 0, 0, 500, 500, 0, 300, 100, 300, 0)
    os2 += b'\0' * 10 + struct.pack('>IIII', 1, 0, 0, 0) + b'PROP' + struct.pack('>HHH', 0x40, 32, 0xFFFF)
    os2 += struct.pack('>hhhHH', ALTO, -BAJO, 0, ALTO, BAJO) + struct.pack('>II', 1, 0) + struct.pack('>hhHHH', 700, 700, 0, 32, 1)
    t = {
        b'OS/2': os2, b'cmap': cmap, b'glyf': b''.join(datos),
        b'head': struct.pack('>IIIIHHQQhhhhHHhhh', 0x10000, 0x10000, 0, 0x5F0F3CF5, 3, 1000, 0, 0, 0, -BAJO, 900, ALTO, 0, 8, 2, 1, 0),
        b'hhea': struct.pack('>IhhhHhhhhhhhhhhhH', 0x10000, ALTO, -BAJO, 0, max(anchos), 0, 0, 900, 1, 0, 0, 0, 0, 0, 0, 0, n),
        b'hmtx': b''.join(struct.pack('>Hh', a, struct.unpack('>h', d[2:4])[0] if d else 0) for a, d in zip(anchos, datos)),
        b'loca': struct.pack(f'>{n + 1}I', *loca),
        b'maxp': struct.pack('>IHHHHHHHHHHHHHH', 0x10000, n, 200, 50, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0),
        b'name': struct.pack('>HHH', 0, len(txt), 6 + 12 * len(txt)) + rec + cad,
        b'post': struct.pack('>IIhhIIIII', 0x30000, 0, 0, 0, 0, 0, 0, 0, 0),
    }
    suma = lambda b: sum(struct.unpack(f'>{len(b) // 4}I', b)) & 0xFFFFFFFF
    k = len(t)
    p2 = 1 << (k.bit_length() - 1)
    cab = struct.pack('>IHHHH', 0x10000, k, p2 * 16, k.bit_length() - 1, k * 16 - p2 * 16)
    off, cuerpo = 12 + 16 * k, b''
    for tag in sorted(t):
        d = t[tag] + b'\0' * (-len(t[tag]) % 4)
        cab += tag + struct.pack('>III', suma(d), off + len(cuerpo), len(t[tag]))
        cuerpo += d
    todo = bytearray(cab + cuerpo)
    ajuste = (0xB1B0AFBA - suma(bytes(todo))) & 0xFFFFFFFF
    i = todo.index(b'head')
    h = struct.unpack('>I', todo[i + 8:i + 12])[0]
    todo[h + 8:h + 12] = struct.pack('>I', ajuste)
    open(path, 'wb').write(todo)


escribir('resources/fuentes/refineria.ttf', 'Refineria', False)
escribir('resources/fuentes/refineria_gruesa.ttf', 'Refineria Gruesa', True)
