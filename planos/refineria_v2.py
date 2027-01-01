"""Plano propuesto para la Refineria. Comprueba que se pueda recorrer y lo dibuja.

  python planos/refineria_v2.py     -> planos/refineria_v2.svg
  python planos/refineria_v2.py --nivel   ademas escribe scenes/levels/refineria_v2.tscn

Medidas en px de mundo. Un bloque es (x0, y0, x1, y1), con y hacia abajo.
"""
import os
import sys

W, H, PISO = 4000, 1200, 1140
SALTO, PASO, VX, VY, G = 172, 48, 420, 700, 1300  # SALTO deja 16 px de aire

BLOQUES = {
    # Oeste: tanques
    'T1': (180, 990, 460, 1014), 'T2': (620, 810, 860, 834), 'T3': (0, 844, 240, 868), 'T4': (342, 673, 602, 697),
    'valvulas techo': (560, 970, 900, 994), 'valvulas izq': (560, 994, 584, 1044), 'valvulas der': (876, 994, 900, 1044),
    'puente': (980, 800, 1200, 824),
    # Centro: sala de bombas, dos pisos
    'balcon izq': (1080, 970, 1250, 994), 'balcon der': (2250, 970, 2420, 994),
    'entrepiso a': (1250, 970, 1700, 994), 'entrepiso b': (1840, 970, 2250, 994),
    'techo a': (1250, 797, 1400, 821), 'techo b': (1500, 800, 2250, 824),
    'bajo izq': (1250, 994, 1274, 1044), 'bajo der': (2226, 994, 2250, 1044), 'bajo medio': (1500, 994, 1524, 1044),
    'alto izq': (1250, 824, 1274, 874), 'alto der': (2226, 824, 2250, 874), 'alto medio': (1900, 824, 1924, 874),
    'cajon': (1600, 1076, 1664, 1140),
    'B1': (1380, 640, 1620, 664), 'B2': (1860, 640, 2100, 664), 'B3': (1620, 480, 1860, 504),
    # Patio de contenedores
    'pasarela': (2320, 720, 2440, 744), 'P1': (2460, 880, 2620, 904), 'P2': (3120, 880, 3300, 904),
    'contenedor a': (2560, 1020, 2820, 1140), 'contenedor b': (2960, 1020, 3240, 1140),
    'contenedor c': (2700, 760, 3060, 860),
    # Este: torre de control, dos pisos
    'torre piso': (3480, 970, 3700, 994), 'torre piso b': (3800, 970, 3860, 994), 'torre techo': (3480, 800, 3860, 824),
    'torre bajo izq': (3480, 994, 3504, 1044), 'torre bajo der': (3836, 994, 3860, 1044),
    'torre alto izq': (3480, 824, 3504, 874), 'torre alto der': (3836, 824, 3860, 874),
    'E1': (3480, 640, 3720, 664), 'E2': (3240, 500, 3440, 524),
    # Puente grua: el recorrido de arriba, con la cabina en el medio. A mas de un salto de las
    # dos plataformas de jetpack, o dejarian de pedirlo.
    'colgante a': (690, 510, 890, 534), 'colgante b': (950, 425, 1110, 449), 'grua izq': (1170, 340, 1560, 364),
    'grua der': (1900, 340, 2330, 364), 'cabina techo': (1980, 190, 2250, 214),
    'cabina izq': (1980, 214, 2004, 244), 'cabina der': (2226, 214, 2250, 244),
    'carga': (2480, 420, 2740, 500), 'colgante c': (2880, 440, 3100, 464),
    # Solo con jetpack
    'alta izq': (600, 150, 840, 174), 'alta der': (3040, 150, 3280, 174),
}
ALTAS = {'alta izq', 'alta der'}
ESCALERAS = [(960, 800, 1140), (3462, 799, 1139)]  # x, arriba, abajo
COFRES = [(660, 1140), (412, 673), (2050, 970), (1960, 1140), (1740, 480), (2880, 760), (2890, 1140), (3560, 1140), (2150, 340)]
# Arma fuerte con granadas, solo donde hace falta el jetpack.
PREMIOS = [(740, 150), (3140, 150)]
MAQUINAS = [(250, 990), (1390, 1140), (3580, 970)]
TACHOS = [(830, 1140), (650, 810), (2170, 1140), (1570, 970), (2200, 800), (1890, 640), (2640, 1020), (3010, 1020), (3650, 1140), (630, 150), (3250, 150), (1210, 340), (2700, 420)]
CAPSULAS = [(76, 1140), (3640, 800)]
APARICIONES = [(200, 1140), (3930, 1140), (1020, 1140), (2480, 1140), (90, 844), (3600, 640), (1450, 640), (3210, 880)]
LAMPARAS = [(320, 950), (472, 635), (800, 772), (1090, 762), (1165, 932), (1500, 602), (1740, 442), (2000, 602), (1300, 762), (1950, 762), (2335, 932), (2380, 682), (2540, 842), (2980, 722), (3260, 842), (3800, 762), (3560, 602), (3340, 462), (720, 112), (3160, 112), (330, 1118), (1160, 1118), (2500, 1118), (3350, 1118), (3930, 1118),
            (790, 472), (1365, 302), (2295, 302), (2115, 152), (2590, 382), (2990, 402)]

# Lo techado: lleva pared de fondo y ninguna lampara adentro.
INTERIORES = [(584, 994, 876, 1140), (1274, 824, 2226, 1140), (2820, 1020, 2960, 1140), (3504, 824, 3836, 1140), (2004, 214, 2226, 340)]
# De que color va cada contenedor. Ninguno rojo: lo rojo explota.
PINTURA = {'contenedor a': 'azul', 'contenedor b': 'ocre', 'contenedor c': 'verde', 'carga': 'azul'}
# Bocas de vapor: x, y, para donde sopla.
VAPOR = [(508, 836, 1), (912, 700, 1), (1222, 640, -1), (2168, 640, 1), (2568, 660, 1), (3442, 700, -1), (3898, 640, 1)]


def verificar():
    pisos = {n: b for n, b in BLOQUES.items() if b[2] - b[0] > 40}
    pisos['suelo'] = (16, PISO, W - 16, H)

    def pisable(n, x):
        """Si hay lugar para estar parado en x sobre n."""
        y = pisos[n][1]
        return not any(b[0] < x + 16 and b[2] > x - 16 and b[1] < y and b[3] > y - PASO for m, b in BLOQUES.items() if m != n)

    def libre(x0, x1, y0, y1):
        return not any(b[0] < x1 and b[2] > x0 and b[1] < y1 and b[3] > y0 for b in BLOQUES.values())

    def llega(a, b):
        A, B = pisos[a], pisos[b]
        sube = A[1] - B[1]
        if sube > SALTO:
            return False
        for xa in range(int(A[0]) + 17, int(A[2]) - 16, 12):
            if not pisable(a, xa):
                continue
            for xb in (B[0] + 6, B[2] - 6) if B is not pisos['suelo'] else range(40, W - 40, 60):
                t = (VY + (VY * VY - 2 * G * max(sube, 0)) ** .5) / G if sube > 0 else (VY + (VY * VY + 2 * G * -sube) ** .5) / G
                if abs(xb - xa) > VX * t * .8:
                    continue
                # Sube derecho donde esta y cruza a la altura del destino.
                alto = min(A[1], B[1]) - PASO - 8
                if libre(xa - 16, xa + 16, alto, A[1]) and libre(min(xa, xb) - 16, max(xa, xb) + 16, alto, min(A[1], B[1])):
                    return True
        return False

    vistos, cola = {'suelo'}, ['suelo']
    for x, y0, y1 in ESCALERAS:
        assert libre(x - 17, x + 17, y0 - 58, y1), ('escalera tapada', x)
        for n, b in pisos.items():
            if abs(b[1] - y0) <= 3 and min(abs(b[0] - x), abs(b[2] - x)) < 80:
                vistos.add(n); cola.append(n)
    while cola:
        a = cola.pop()
        for b in pisos:
            if b not in vistos and llega(a, b):
                vistos.add(b); cola.append(b)
    faltan = set(pisos) - vistos
    print('no se llega saltando:', sorted(faltan))
    assert faltan == ALTAS, faltan ^ ALTAS

    cosas = [('cofre', c, 26, 36) for c in COFRES] + [('maquina', c, 24, 76) for c in MAQUINAS] + [('premio', c, 28, 64) for c in PREMIOS] + \
            [('tacho', c, 16, 44) for c in TACHOS] + [('capsula', c, 32, 108) for c in CAPSULAS] + \
            [('aparicion', c, 16, 48) for c in APARICIONES]
    for q, (x, y), m, h in cosas:
        assert any(b[1] == y and b[0] <= x - m and b[2] >= x + m for b in pisos.values()), (q, x, y, 'en el aire')
        assert libre(x - m, x + m, y - h, y), (q, x, y, 'no entra')
    for a in APARICIONES:
        for t in TACHOS:
            assert ((a[0] - t[0]) ** 2 + (a[1] - t[1]) ** 2) ** .5 > 170, ('aparece junto a un tacho', a, t)
    usables = [(x, y, 46) for x, y in COFRES] + [(x, y, 42) for x, y in MAQUINAS] + [(x, y, 34) for x, y in CAPSULAS]
    for i, a in enumerate(usables):
        for b in usables[i + 1:]:
            assert abs(a[0] - b[0]) > a[2] + b[2] or abs(a[1] - b[1]) > 68, ('comparten la tecla E', a, b)
    print('ok:', len(BLOQUES), 'bloques,', len(COFRES), 'cofres,', len(TACHOS), 'tachos')


def dibujar():
    E, ALTO = .32, 384
    o = ['<svg width="100%" viewBox="0 0 680 900" role="img" xmlns="http://www.w3.org/2000/svg"><title>Plano propuesto de la Refinería</title>'
         '<desc>Vista de costado en dos mitades: arriba el oeste y el centro, abajo el centro, el patio y la torre.</desc>']
    r = lambda v: f'{v:.1f}'.rstrip('0').rstrip('.')
    for fila, x0 in enumerate((0, 2000)):
        top = 40 + fila * 420
        X, Y = lambda x: 20 + (x - x0) * E, lambda y: top + y * E
        def rect(b, c, extra=''):
            a, z = max(b[0], x0), min(b[2], x0 + 2000)
            if z > a:
                o.append(f'<rect x="{r(X(a))}" y="{r(Y(b[1]))}" width="{r((z - a) * E)}" height="{r((b[3] - b[1]) * E)}" fill="{c}"{extra}/>')
        o.append(f'<text class="th" x="20" y="{top - 12}">{("Mitad izquierda: tanques y sala de bombas", "Mitad derecha: patio de contenedores y torre")[fila]}</text>')
        rect((x0, 0, x0 + 2000, H), '#1f2a38')
        for z in INTERIORES:
            rect(z, '#0c1119')
        for x, y in LAMPARAS:
            if x0 <= x < x0 + 2000:
                o.append(f'<circle cx="{r(X(x))}" cy="{r(Y(y))}" r="2.5" fill="#ffe08a"/>')
        for x, a, b in ESCALERAS:
            rect((x - 17, a, x + 17, b), '#b98a4a', ' opacity=".55"')
        for b in ((0, PISO, W, H), (0, 0, W, 24), (0, 0, 16, H), (W - 16, 0, W, H)):
            rect(b, '#7d8da0')
        for n, b in BLOQUES.items():
            rect(b, '#5cc8f0' if n in ALTAS else '#a9b8c8')
        for pts, m, h, c in ((APARICIONES, 12, 48, '#ffffff'), (COFRES, 26, 36, '#f0a830'), (PREMIOS, 28, 50, '#ffe066'), (MAQUINAS, 24, 76, '#c79bff'), (TACHOS, 16, 44, '#ff4a3d'), (CAPSULAS, 32, 108, '#3ddc6e')):
            for x, y in pts:
                rect((x - m, y - h, x + m, y), c)
    for i, (c, t) in enumerate((('#ff4a3d', 'Tacho explosivo'), ('#f0a830', 'Cofre'), ('#c79bff', 'Inyecciones'), ('#3ddc6e', 'Teletransporte'), ('#5cc8f0', 'Solo con jetpack'), ('#ffe08a', 'Lámpara'), ('#0c1119', 'Interior oscuro'), ('#888888', 'Aparición (blanco)'))):
        x, y = 20 + (i % 4) * 160, 860 + i // 4 * 20
        o.append(f'<rect x="{x}" y="{y - 10}" width="12" height="12" fill="{c}" stroke="#888" stroke-width=".5"/><text class="ts" x="{x + 18}" y="{y}">{t}</text>')
    o.append('</svg>')
    s = ''.join(o).replace('viewBox="0 0 680 900"', 'viewBox="0 0 680 910"')
    open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'refineria_v2.svg'), 'w', encoding='utf8').write(s)
    print(len(s))


verificar()
dibujar()


OBJETOS = [(400, 990), (760, 810), (200, 844), (552, 673), (730, 970), (1090, 800), (1165, 970), (1570, 640), (2020, 640),
           (1650, 480), (1350, 970), (1950, 970), (1700, 800), (1760, 1140), (2350, 970), (2380, 720), (2540, 880), (3160, 880),
           (3010, 760), (3680, 970), (3760, 800), (3690, 640), (3340, 500), (500, 1140), (3330, 1140), (3720, 1140),
           (750, 510), (1030, 425), (1480, 340), (2060, 190), (2540, 420), (2930, 440)]
MADERA = {'T2', 'T4', 'B1', 'B2', 'P1', 'P2', 'E2', 'cajon'}
FRIAS = {(720, 112), (3160, 112), (1740, 442), (3560, 602), (2380, 682), (1365, 302), (2115, 152), (2990, 402)}


def nivel():
    """Escribe scenes/levels/refineria_v2.tscn. OJO: pisa lo que se haya movido a mano en el editor."""
    raiz = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
    s = open(os.path.join(raiz, 'scenes/levels/arena_01.tscn'), encoding='utf8').read()
    # Los recursos son los mismos que los de la Refineria de siempre.
    s = s[:s.index('[node name="Arena01"')].replace(' uid="uid://div5adg4lwgo2"', '')
    nodo = lambda n, t, p, *props: f'[node name="{n}" {t} parent="{p}"]\n' + ''.join(q + '\n' for q in props) + '\n'
    caja = lambda n: nodo(n, 'type="Node2D"', '.')
    s += ('[node name="RefineriaV2" type="Node2D"]\nscript = ExtResource("1_level")\n'
          f'size = Vector2({W}, {H})\ntitle = "Refinería"\n\n')
    s += nodo('Background', 'type="ColorRect"', '.', f'offset_right = {W}.0', f'offset_bottom = {H}.0', 'mouse_filter = 2',
              'color = Color(0.105882354, 0.12156863, 0.16470589, 1)')
    s += nodo('Penumbra', 'type="CanvasModulate"', '.', 'color = Color(0.29803923, 0.32941177, 0.45490196, 1)')
    s += caja('Lights')
    for i, (x, y) in enumerate(LAMPARAS):
        suelo = y > 1080
        s += nodo(f'L{i + 1}', 'type="PointLight2D"', 'Lights', f'position = Vector2({x}, {y})',
                  'color = Color(0.55, 0.85, 1, 1)' if (x, y) in FRIAS else 'color = Color(1, 0.63, 0.32, 1)',
                  f'energy = {0.55 if suelo else 1.3}', 'shadow_enabled = true', 'shadow_filter = 1', 'shadow_filter_smooth = 3.0',
                  'texture = SubResource("GradientTexture2D_light")', f'texture_scale = {1.1 if suelo else 0.85}', 'height = 70.0')
    # Antes de Arte, que los tapa: son la medida de lo techado, y de ahi salen sus paredes.
    s += caja('Interiores')
    for i, (x0, y0, x1, y1) in enumerate(INTERIORES):
        s += nodo(f'Fondo{i + 1}', 'type="ColorRect"', 'Interiores', f'offset_left = {x0}.0', f'offset_top = {y0}.0',
                  f'offset_right = {x1}.0', f'offset_bottom = {y1}.0', 'mouse_filter = 2', 'color = Color(0.13, 0.15, 0.19, 1)')
    vapor = ', '.join(f'Vector3({x}, {y}, {d})' for x, y, d in VAPOR)
    s += nodo('Arte', 'type="Node2D"', '.', 'script = ExtResource("8_arte")', f'level_size = Vector2({W}, {H})', 'variant = "_v2"',
              f'steam = Array[Vector3]([{vapor}])')
    s += caja('Geometry')

    def bloque(n, b, material, textura, *mas):
        return nodo(n, 'instance=ExtResource("3_block")', 'Geometry', 'texture_repeat = 2',
                    f'position = Vector2({(b[0] + b[2]) / 2:g}, {(b[1] + b[3]) / 2:g})',
                    f'size = Vector2({b[2] - b[0]}, {b[3] - b[1]})', f'surface = "{material}"', f'texture = ExtResource("{textura}")', *mas)
    s += bloque('Ground', (0, PISO, W, H), 'concreto', '4_concreto')
    s += bloque('WallLeft', (0, 0, 16, H), 'concreto', '5_ladrillo')
    s += bloque('WallRight', (W - 16, 0, W, H), 'concreto', '5_ladrillo')
    s += bloque('Ceiling', (16, 0, W - 16, 24), 'metal', '6_chapa', 'casts_shadow = false')
    for n, b in BLOQUES.items():
        nombre = ''.join(p[:1].upper() + p[1:] for p in n.split())
        madera = n in MADERA
        # Un piso frena pero no esconde; una pared, un contenedor y un cajon si.
        s += bloque(nombre, b, 'madera' if madera else 'metal', '7_madera' if madera else '6_chapa',
                    *(['blocks_sight = false'] if b[3] - b[1] == 24 and b[2] - b[0] > 24 else []),
                    *([f'paint = "{PINTURA[n]}"'] if n in PINTURA else []))
    s += caja('Decor') + caja('Ladders')
    for i, (x, a, b) in enumerate(ESCALERAS):
        s += nodo(f'Ladder{i + 1}', 'type="Node2D"', 'Ladders', f'position = Vector2({x}, {a})', 'script = ExtResource("2_lad")', f'height = {b - a}.0')
    s += caja('Capsules')
    for n, (x, y) in zip(('Izquierda', 'Derecha'), CAPSULAS):
        s += nodo(n, 'type="Node2D"', 'Capsules', 'z_index = 1', f'position = Vector2({x}, {y})', 'script = ExtResource("9_cap")')
    for grupo, n, puntos, sube in (('SpawnPoints', 'Spawn', APARICIONES, 40), ('PickupPoints', 'Objeto', OBJETOS, 28),
                                   ('ChestPoints', 'Cofre', COFRES, 0), ('PrizePoints', 'Premio', PREMIOS, 0), ('BarrelPoints', 'Tacho', TACHOS, 0), ('MachinePoints', 'Maquina', MAQUINAS, 0)):
        s += caja(grupo) + ''.join(nodo(f'{n}{i + 1}', 'type="Marker2D"', grupo, f'position = Vector2({x}, {y - sube})') for i, (x, y) in enumerate(puntos))
    open(os.path.join(raiz, 'scenes/levels/refineria_v2.tscn'), 'w', encoding='utf8', newline='\n').write(s.rstrip('\n') + '\n')


if '--nivel' in sys.argv:
    nivel()
