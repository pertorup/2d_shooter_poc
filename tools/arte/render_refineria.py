"""Modela y renderiza el kit de la refineria. Se corre con:

  blender -b --factory-startup -P tools/arte/render_refineria.py -- <salida> [asset ...]

Lee las plataformas de arena_01.tscn, asi que las estructuras del fondo sostienen
al mapa real: si se mueve una plataforma, se vuelve a correr esto y las columnas
la siguen. Cada asset sale en tres imagenes (color, normal, emision) al triple de
resolucion; `pixelar.py` las convierte en el pixel art que usa el juego.

Unidades: 100 px de mundo = 1 unidad. x a la derecha, z = -y del juego, y = fondo.
"""
import bpy, math, os, random, re, sys

args = sys.argv[sys.argv.index('--') + 1:]
OUT = args[0]
ONLY = set(args[1:])
SS = 3
U = 0.01
os.makedirs(OUT, exist_ok=True)
rnd = random.Random(7)


# ---------------------------------------------------------------- escena
def reset():
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    for m in list(bpy.data.meshes):
        bpy.data.meshes.remove(m)


def setup():
    s = bpy.context.scene
    s.render.engine = 'CYCLES'
    prefs = bpy.context.preferences.addons['cycles'].preferences
    for kind in ('OPTIX', 'CUDA'):
        try:
            prefs.compute_device_type = kind
            prefs.get_devices()
            for d in prefs.devices:
                d.use = d.type != 'CPU'
            s.cycles.device = 'GPU'
            break
        except Exception as e:
            print('sin', kind, e)
    s.cycles.use_denoising = False
    s.cycles.max_bounces = 3
    s.render.film_transparent = True
    s.render.image_settings.file_format = 'PNG'
    s.render.image_settings.color_mode = 'RGBA'
    s.render.resolution_percentage = 100
    s.render.filter_size = 0.8
    w = bpy.data.worlds.new('w')
    s.world = w
    w.use_nodes = True
    bg = next(n for n in w.node_tree.nodes if n.type == 'BACKGROUND')
    bg.inputs[0].default_value = (0.75, 0.88, 1.0, 1)
    bg.inputs[1].default_value = 0.75
    return s


# ---------------------------------------------------------------- materiales
MATS = {}


def lin(h):
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(((v + .055) / 1.055) ** 2.4 if v > .04045 else v / 12.92 for v in c) + (1,)


def material(name, base, dark, wear=None, rust=0.0, scale=6.0, bump=0.25, emit=0.0,
             streak=0.5, rustcol='6e3d27', fino=False, equipo=False):
    """Pintura con mugre en los rincones, chorreaduras, oxido y cantos gastados."""
    if name in MATS:
        return MATS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    t = m.node_tree
    t.nodes.clear()
    N = lambda k, **kw: _node(t, k, **kw)
    L = t.links.new
    out = N('ShaderNodeOutputMaterial')
    geo = N('ShaderNodeNewGeometry')

    def noise(sc, detail=4, vec=None):
        n = N('ShaderNodeTexNoise')
        n.inputs['Scale'].default_value = sc
        n.inputs['Detail'].default_value = detail
        L(vec or geo.outputs['Position'], n.inputs['Vector'])
        return n.outputs[0]

    def ramp(src, a, b):
        r = N('ShaderNodeMapRange')
        r.inputs['From Min'].default_value = a
        r.inputs['From Max'].default_value = b
        L(src, r.inputs['Value'])
        return r.outputs[0]

    def mul(a, b):
        n = N('ShaderNodeMath')
        n.operation = 'MULTIPLY'
        L(a, n.inputs[0])
        if isinstance(b, float):
            n.inputs[1].default_value = b
        else:
            L(b, n.inputs[1])
        return n.outputs[0]

    def mix(f, a, b):
        n = N('ShaderNodeMixRGB')
        L(f, n.inputs[0])
        for i, v in ((1, a), (2, b)):
            if isinstance(v, tuple):
                n.inputs[i].default_value = v
            else:
                L(v, n.inputs[i])
        return n.outputs[0]

    col = mix(ramp(noise(scale), .38, .64), lin(dark), lin(base))
    st = N('ShaderNodeVectorMath')
    st.operation = 'MULTIPLY'
    st.inputs[1].default_value = (22, 22, 1.6)
    L(geo.outputs['Position'], st.inputs[0])
    streaks = noise(1.0, 3, st.outputs[0])
    col = mix(mul(ramp(streaks, .5, .72), streak), col, lin(dark))
    if rust > 0:
        r = mul(ramp(noise(scale * 1.5, 10), .64 - rust * .2, .80 - rust * .2),
                ramp(noise(scale * 5, 6), .3, .56))
        col = mix(r, col, lin(rustcol))
        col = mix(mul(ramp(streaks, .52, .62), rust), col, lin('54301f'))
    ao = N('ShaderNodeAmbientOcclusion')
    ao.inputs['Distance'].default_value = .035 if fino else .12
    col = mix(ramp(ao.outputs['AO'], .85, .35), col, lin('0d1116'))
    if wear:
        bev = N('ShaderNodeBevel')
        bev.samples = 6
        bev.inputs['Radius'].default_value = .009 if fino else .016
        dot = N('ShaderNodeVectorMath')
        dot.operation = 'DOT_PRODUCT'
        L(bev.outputs[0], dot.inputs[0])
        L(geo.outputs['Normal'], dot.inputs[1])
        edge = mul(ramp(dot.outputs['Value'], .985, .86), ramp(noise(scale * 2.2), .36, .52))
        col = mix(edge, col, lin(wear))

    bp = N('ShaderNodeBump')
    bp.inputs['Strength'].default_value = bump
    bp.inputs['Distance'].default_value = .02
    L(noise(scale * 4), bp.inputs['Height'])
    bev2 = N('ShaderNodeBevel')
    bev2.samples = 6
    bev2.inputs['Radius'].default_value = .012
    L(bev2.outputs[0], bp.inputs['Normal'])

    diff = N('ShaderNodeBsdfDiffuse')
    L(col, diff.inputs[0])
    L(bp.outputs[0], diff.inputs['Normal'])

    # Normal de pantalla: x derecha, y arriba, z hacia la camara.
    sep = N('ShaderNodeSeparateXYZ')
    L(bp.outputs[0], sep.inputs[0])
    comb = N('ShaderNodeCombineXYZ')
    for src, dst, sg in ((0, 0, .5), (2, 1, .5), (1, 2, -.5)):
        n = N('ShaderNodeMath')
        n.operation = 'MULTIPLY_ADD'
        n.inputs[1].default_value = sg
        n.inputs[2].default_value = .5
        L(sep.outputs[src], n.inputs[0])
        L(n.outputs[0], comb.inputs[dst])
    en = N('ShaderNodeEmission')
    L(comb.outputs[0], en.inputs[0])
    ee = N('ShaderNodeEmission')
    # `equipo` marca lo que toma el color del jugador; ver personaje.py
    ee.inputs[0].default_value = lin(base) if emit else (1, 1, 1, 1) if equipo else (0, 0, 0, 1)
    if emit:
        diff = N('ShaderNodeEmission')
        diff.inputs[0].default_value = lin(base)
    MATS[name] = m
    m['modes'] = 1
    MODES[name] = {'color': diff.outputs[0], 'normal': en.outputs[0], 'emit': ee.outputs[0],
                   'out': out}
    return m


MODES = {}


def _node(t, k, **kw):
    n = t.nodes.new(k)
    for a, b in kw.items():
        setattr(n, a, b)
    return n


def set_mode(mode):
    for name, m in MATS.items():
        md = MODES[name]
        m.node_tree.links.new(md[mode], md['out'].inputs['Surface'])


FINO = dict(scale=22.0, bump=.1, streak=.1, fino=True)


def M(n):
    P = {
        'acero': dict(base='6f8190', dark='43525f', wear='b9c9d2', rust=.25),
        'acero2': dict(base='4c5d6b', dark='2f3c47', wear='8296a3', rust=.35),
        'viga': dict(base='7c8d99', dark='51616d', wear='d3dee2', rust=.45),
        'oxido': dict(base='8d5433', dark='57321f', wear='c98a58', rust=.6),
        'hormigon': dict(base='8f9694', dark='666e70', wear='b9beb9', scale=8, bump=.6, streak=.7),
        'hormigon2': dict(base='69716f', dark='4a5355', wear='8b928f', scale=7, bump=.6, streak=.8),
        'madera': dict(base='a27549', dark='6b4729', wear='cfa372', scale=9, bump=.7, streak=.2),
        'goma': dict(base='34393f', dark='202429', wear='5c656d', scale=9, bump=.3, streak=.3),
        'amarillo': dict(base='d9a02c', dark='9a6b1c', wear='efd28a', rust=.35),
        'rojo': dict(base='a63f2d', dark='6b2820', wear='d98a6a', rust=.35),
        'verde': dict(base='3f7a72', dark='28504d', wear='8fbcb0', rust=.4),
        'crema': dict(base='a7a894', dark='74776b', wear='d5d6c4', rust=.4),
        'azul': dict(base='3b6b8c', dark='26485f', wear='8fb4c9', rust=.5),
        'ocre': dict(base='a8702f', dark='70491f', wear='d9ab6c', rust=.5),
        'negro': dict(base='14191f', dark='0c1014', wear='2c363f'),
        # personaje y armas: poca mugre y sin oxido, a esta escala ensucia la lectura
        'equipo': dict(base='d6d9dc', dark='b4b9be', wear='ffffff', equipo=True, **FINO),
        'tela': dict(base='46525f', dark='35404c', wear='6f7f8d', **FINO),
        'armadura': dict(base='6d7b87', dark='515e6a', wear='b4c4cf', **FINO),
        'claro': dict(base='a9b5bd', dark='84929c', wear='e4ecef', **FINO),
        'cuero': dict(base='7d5638', dark='5b3d28', wear='b98a5e', **FINO),
        'madera_a': dict(base='9a5f35', dark='734325', wear='cf935c', **FINO),
        'oliva': dict(base='6f7d56', dark='525e41', wear='a5b286', **FINO),
        'naranja': dict(base='e98a35', dark='c56b22', wear='ffc27a', **FINO),
        'celeste': dict(base='62b6c4', dark='468e9c', wear='a8e2ea', **FINO),
        'vidrio': dict(base='9be8ee', dark='62c3d0', wear='effdff', **FINO),
        'e_calida': dict(base='ffc46b', dark='ffc46b', emit=1),
        'e_roja': dict(base='ff4a35', dark='ff4a35', emit=1),
        'e_cian': dict(base='6fe6e0', dark='6fe6e0', emit=1),
    }
    return material(n, **P[n])


# ---------------------------------------------------------------- piezas (px del juego)
def finish(o, mat, bevel=0.0, smooth=False):
    o.data.materials.clear()
    o.data.materials.append(M(mat))
    if smooth:
        for p in o.data.polygons:
            p.use_smooth = True
    if bevel:
        b = o.modifiers.new('b', 'BEVEL')
        b.width = bevel * U
        b.segments = 2
    return o


CUBE = None


def _mesh_obj(name, verts, faces):
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.update()
    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    return o


def box(x, y, w, h, d, mat, depth=0.0, rot=0.0, bevel=0.8):
    """Caja: esquina superior izquierda x,y; d de fondo; depth = que tan atras."""
    hw, hh = w * .5 * U, h * .5 * U
    y0, y1 = 0, d * U
    v = [(sx * hw, yy, sz * hh) for yy in (y0, y1) for sz in (-1, 1) for sx in (-1, 1)]
    f = [(0, 1, 3, 2), (5, 4, 6, 7), (4, 0, 2, 6), (1, 5, 7, 3), (2, 3, 7, 6), (4, 5, 1, 0)]
    o = _mesh_obj('box', v, f)
    o.location = ((x + w * .5) * U, depth * U, -(y + h * .5) * U)
    o.rotation_euler = (0, rot, 0)
    return finish(o, mat, min(bevel, w * .3, h * .3))


def tube(p, q, r, mat, seg=20, r2=None):
    """Cilindro entre dos puntos (x, y, fondo) en px."""
    from mathutils import Vector
    a = Vector((p[0] * U, p[2] * U, -p[1] * U))
    b = Vector((q[0] * U, q[2] * U, -q[1] * U))
    d = b - a
    r2 = r if r2 is None else r2
    v, f = [], []
    for i in range(seg):
        t = 2 * math.pi * i / seg
        v.append((r * U * math.cos(t), r * U * math.sin(t), 0))
        v.append((r2 * U * math.cos(t), r2 * U * math.sin(t), d.length))
    for i in range(seg):
        j = (i + 1) % seg
        f.append((2 * i, 2 * j, 2 * j + 1, 2 * i + 1))
    f.append(tuple(2 * i for i in reversed(range(seg))))
    f.append(tuple(2 * i + 1 for i in range(seg)))
    o = _mesh_obj('tube', v, f)
    o.location = a
    o.rotation_mode = 'QUATERNION'
    o.rotation_quaternion = d.to_track_quat('Z', 'Y')
    finish(o, mat)
    for pl in o.data.polygons:
        pl.use_smooth = len(pl.vertices) == 4
    return o


def ball(x, y, r, mat, depth=0.0, sx=1, sz=1):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=40, ring_count=20, radius=r * U,
                                         location=(x * U, depth * U, -y * U))
    o = bpy.context.object
    o.scale = (sx, 1, sz)
    return finish(o, mat, smooth=True)


def pipe(points, r, mat, flange=True, depth=0.0):
    pts = [(p[0], p[1], p[2] if len(p) > 2 else depth) for p in points]
    for a, b in zip(pts, pts[1:]):
        tube(a, b, r, mat)
        L = math.dist(a, b)
        if flange:
            n = max(1, int(L // 150))
            for i in range(n + 1):
                k = min(max(i / n, 7 / max(L, 14)), 1 - 7 / max(L, 14))
                c = [a[j] + (b[j] - a[j]) * k for j in range(3)]
                u = [(b[j] - a[j]) / L for j in range(3)]
                tube([c[j] - u[j] * 2.5 for j in range(3)], [c[j] + u[j] * 2.5 for j in range(3)],
                     r * 1.32, mat)
    for p in pts[1:-1]:
        ball(p[0], p[1], r * 1.04, mat, p[2])


def rivets(x, y, n, step, depth, mat='viga', r=1.5):
    for i in range(n):
        ball(x + i * step, y, r, mat, depth)


def lattice(x, y0, y1, w, mat, depth, t=4.0, step=None):
    """Columna reticulada: dos perfiles y diagonales."""
    d = 18
    step = step or w * 1.15
    for dd in (depth, depth + d):
        box(x - w / 2, y0, t, y1 - y0, t, mat, dd)
        box(x + w / 2 - t, y0, t, y1 - y0, t, mat, dd)
    n = max(1, round((y1 - y0) / step))
    s = (y1 - y0) / n
    for i in range(n):
        a, b = y0 + i * s, y0 + (i + 1) * s
        box(x - w / 2, a, w, t * .7, d, mat, depth)
        q = (x - w / 2 + 2, x + w / 2 - 2)
        q = q if i % 2 else q[::-1]
        tube((q[0], a, depth + 1), (q[1], b, depth + 1), t * .36, mat, 6)
        tube((q[1], a, depth + d), (q[0], b, depth + d), t * .36, mat, 6)


def truss(x0, x1, y, h, mat, depth, t=4.0):
    d = 16
    box(x0, y, x1 - x0, t, d, mat, depth)
    box(x0, y + h - t, x1 - x0, t, d, mat, depth)
    n = max(1, round((x1 - x0) / (h * 1.15)))
    s = (x1 - x0) / n
    for i in range(n):
        a = x0 + i * s
        box(a, y, t * .8, h, d, mat, depth)
        ya, yb = (y + 2, y + h - 2) if i % 2 else (y + h - 2, y + 2)
        tube((a, ya, depth + 1), (a + s, yb, depth + 1), t * .4, mat, 6)
    box(x1 - t * .8, y, t * .8, h, d, mat, depth)


def rail(x0, x1, y, mat, depth, h=26):
    n = max(1, round((x1 - x0) / 34))
    for i in range(n + 1):
        x = x0 + (x1 - x0) * i / n
        tube((x, y, depth), (x, y - h, depth), 1.1, mat, 6)
    tube((x0, y - h, depth), (x1, y - h, depth), 1.4, mat, 6)
    tube((x0, y - h * .5, depth), (x1, y - h * .5, depth), 1.0, mat, 6)


def cage_lamp(x, y, depth, mat='e_calida', r=4):
    box(x - r - 1, y - r - 4, r * 2 + 2, 4, 9, 'acero2', depth - 4)
    ball(x, y, r, mat, depth, sz=1.2)
    for k in (-1, 0, 1):
        tube((x + k * r, y - r, depth - r - 1), (x + k * r, y + r + 2, depth - r - 1), .6, 'acero', 6)


# ---------------------------------------------------------------- render
def shoot(name, x, y, w, h, samples=48, sun=2.2, emit=True, normal=True):
    s = bpy.context.scene
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam'))
    s.collection.objects.link(cam)
    cam.data.type = 'ORTHO'
    cam.data.ortho_scale = max(w, h) * U
    cam.location = ((x + w / 2) * U, -30, -(y + h / 2) * U)
    cam.rotation_euler = (math.pi / 2, 0, 0)
    cam.data.clip_end = 100
    s.camera = cam
    sl = bpy.data.lights.new('sun', 'SUN')
    sl.energy = sun
    sl.angle = .5
    sl.color = (.92, .97, 1)
    so = bpy.data.objects.new('sun', sl)
    so.rotation_euler = (math.radians(38), math.radians(-24), 0)
    s.collection.objects.link(so)
    s.render.resolution_x = round(w * SS)
    s.render.resolution_y = round(h * SS)
    for mode in ['color'] + (['normal'] if normal else []) + (['emit'] if emit else []):
        set_mode(mode)
        s.view_settings.view_transform = 'Raw' if mode == 'normal' else 'Standard'
        s.cycles.samples = samples if mode == 'color' else 16
        s.render.filepath = os.path.join(OUT, f'{name}_{mode}.png')
        bpy.ops.render.render(write_still=True)
    print('LISTO', name, flush=True)


# ---------------------------------------------------------------- plataformas del mapa
def level(path='scenes/levels/arena_01.tscn'):
    t = open(path, encoding='utf8').read()
    r = []
    for b in re.split(r'\n(?=\[node)', t):
        if 'parent="Geometry"' not in b:
            continue
        g = lambda k, d: (lambda q: tuple(map(float, q[1].split(','))) if q else d)(
            re.search(r'\n' + k + r' = Vector2\(([^)]*)\)', b))
        c, sz = g('position', (0, 0)), g('size', (240, 24))
        r.append((re.search('name="([^"]+)"', b)[1], c[0] - sz[0] / 2, c[1] - sz[1] / 2, *sz))
    return r


# ================================================================ ASSETS
def a_deck_metal():
    for x0 in (0,):
        box(0, 0, 192, 5, 34, 'viga', 0, bevel=1)
        box(0, 19, 192, 5, 34, 'viga', 0, bevel=1)
        box(1, 5, 190, 14, 4, 'acero2', 12, bevel=0)
        for i in range(7):
            box(i * 32 - (2 if 0 < i < 6 else 0 if i == 0 else 4), 5, 4, 14, 12, 'viga', 2)
        for i in range(6):
            rivets(i * 32 + 9, 9, 2, 14, 12)
            rivets(i * 32 + 9, 15, 2, 14, 12)
        # franja de peligro solo en las puntas: marca el borde desde lejos
        for e in (3, 173):
            box(e, 1, 16, 3.4, 2, 'amarillo', -1.2, bevel=.4)
    for x in (48, 144):
        box(x - 9, 24, 18, 4, 14, 'acero2', 6)
        tube((x, 28, 12), (x, 33, 12), 3, 'acero', 10)
    pipe([(0, 31, 16), (192, 31, 16)], 2.6, 'oxido', flange=False)
    shoot('deck_metal', 0, 0, 192, 40)


def a_deck_concreto():
    r = random.Random(3)
    for i in range(6):
        box(i * 32 + .5, 0, 31, 24, 34, 'hormigon', r.uniform(0, 1.5), bevel=1.6)
    box(0, 2, 192, 20, 20, 'hormigon2', 6, bevel=0)
    for i in range(9):   # grietas y golpes, hundidos y no pegados encima
        x = r.uniform(6, 180)
        y = r.uniform(3, 18)
        for k in range(3):
            box(x + k * 2, y + k * 2.2, 2.6, 1, 1, 'hormigon2', -.3, rot=r.uniform(-.9, .9), bevel=0)
    for x in (18, 82, 146):
        tube((x, 24, 9), (x + 3, 33, 9), .9, 'oxido', 6)
        tube((x + 6, 24, 9), (x + 5, 30, 9), .9, 'oxido', 6)
    box(0, 24, 192, 4, 10, 'acero2', 12)
    for e in (2, 164):
        box(e, 3, 26, 3, 1, 'amarillo', -1, bevel=.3)
    shoot('deck_concreto', 0, 0, 192, 40)


def a_deck_madera():
    r = random.Random(5)
    x = 0
    while x < 192:
        w = min(r.choice((22, 32, 42)), 192 - x)
        if x in (0,):
            w = 32
        box(x + .4, r.uniform(0, .8), w - .8, 9, 34, 'madera', r.uniform(0, 2), bevel=1)
        rivets(x + 4, 5, 2, w - 8, -.2, 'acero2', 1.1)
        x += w
    for a, b in ((0, 96), (96, 192)):
        box(a + .3, 10, b - a - .6, 13, 26, 'madera', 5, bevel=1.4)
    for x in (4, 92, 100, 180):
        box(x - 2, 8, 9, 16, 3, 'acero2', 2)
        rivets(x + 2.5, 12, 1, 1, 1)
        rivets(x + 2.5, 20, 1, 1, 1)
    for x in (48, 144):
        box(x - 5, 23, 10, 11, 12, 'madera', 9)
    shoot('deck_madera', 0, 0, 192, 40)


def a_deck_goma():
    # Cinta transportadora: la goma se reconoce por los rodillos.
    box(0, 0, 192, 6, 34, 'goma', 0, bevel=2)
    box(0, 19, 192, 5, 34, 'goma', 0, bevel=2)
    for i in range(24):
        box(i * 8 + 1, -.4, 3.4, 2, 34, 'goma', -1, bevel=.5)
    for i in range(12):
        x = 8 + i * 16
        tube((x, 12.5, 2), (x, 12.5, 30), 5.6, 'acero', 18)
        tube((x, 12.5, -1), (x, 12.5, 4), 2, 'viga', 10)
    box(0, 11, 192, 3, 3, 'amarillo', 7, bevel=.5)
    for x in (48, 144):
        box(x - 6, 23, 12, 8, 14, 'acero2', 8)
    shoot('deck_goma', 0, 0, 192, 40)


def a_fill(kind):
    if kind == 'metal':
        for i in range(2):
            for j in range(2):
                box(i * 64 + 1, j * 64 + 1, 62, 62, 8, 'acero', 0, bevel=1.5)
                for k in range(5):
                    for (a, b) in ((6 + k * 12.5, 5), (6 + k * 12.5, 59)):
                        ball(i * 64 + a, j * 64 + b, 1.5, 'viga', -.2)
        box(70, 74, 46, 42, 3, 'acero2', -2)
        for k in range(5):
            box(74, 79 + k * 7, 38, 3, 3, 'negro', -3)
    elif kind == 'concreto':
        for i in range(2):
            box(i * 64 + .5, .5, 63, 127, 8, 'hormigon', 0, bevel=1.4)
            for a in (14, 50):
                for b in (18, 82):
                    tube((i * 64 + a, b, -2), (i * 64 + a, b, 1), 2.6, 'hormigon2', 12)
    elif kind == 'madera':
        for j in range(8):
            box(.4, j * 16 + .4, 127, 15.2, 8, 'madera', (j * 37 % 5) * .4, bevel=1)
        for x in (4, 112):
            box(x, 0, 12, 128, 4, 'madera', -4)
    else:
        for j in range(8):
            tube((0, j * 16 + 8, 6), (128, j * 16 + 8, 6), 7.6, 'goma', 20)
        for x in (20, 96):
            box(x, 0, 8, 128, 4, 'acero2', -5)
    shoot('fill_' + kind, 0, 0, 128, 128)


def a_ground():
    # Los primeros 26 px son el piso visto en leve picada: ahi van los reflejos.
    r = random.Random(11)
    for i in range(4):
        box(i * 64 + .3, 0, 63.4, 8.4, 20, 'hormigon2', 6, bevel=.6)
        box(i * 64 - 20 + .3 if i else 0, 9, 63.4 if i else 43, 16.4, 20, 'hormigon2', 5, bevel=.6)
    box(235, 9, 21, 16.4, 20, 'hormigon2', 5, bevel=.6)
    for i in range(4):
        box(i * 64 + .3, 26, 63.4, 7, 40, 'hormigon', 0, bevel=1.4)
    for i in range(16):
        box(i * 16 + 1, 27.5, 8, 3, 1, 'amarillo' if i % 2 else 'negro', -.8, bevel=.2)
    box(0, 33, 256, 27, 4, 'acero2', 22, bevel=0)
    for k, (y, rad, m) in enumerate(((39, 4, 'oxido'), (48, 3, 'verde'), (56, 4.4, 'acero2'))):
        pipe([(0, y, 8), (256, y, 8)], rad, m, flange=False)
    for x in (32, 160):
        box(x - 4, 33, 8, 27, 10, 'viga', -2)
        rivets(x, 38, 1, 1, -2)
        rivets(x, 54, 1, 1, -2)
    shoot('ground', 0, 0, 256, 60)


def a_ladder():
    for x in (0, 30):
        box(x, -10, 4, 68, 6, 'viga', 0, bevel=1)
    for y in (12, 36):
        tube((2, y, 3), (32, y, 3), 1.9, 'amarillo', 10)
    shoot('ladder', 0, 0, 34, 48)


def a_lamp():
    box(18, 58, 12, 4, 12, 'acero2', 0)
    tube((24, 60, 6), (24, 28, 6), 1.9, 'acero2', 10)
    box(14, 10, 20, 5, 14, 'viga', -2, bevel=1.5)
    ball(24, 22, 5.5, 'e_calida', 4, sz=1.15)
    for k in (-1, -.35, .35, 1):
        tube((24 + 7 * k, 14, -3), (24 + 6 * k, 30, -3), .8, 'viga', 6)
    box(17, 29, 14, 3, 12, 'viga', -2)
    shoot('lamp', 0, 0, 48, 62)


def a_bollard():
    box(16, 12, 16, 28, 14, 'hormigon', 0, bevel=2)
    box(16, 30, 16, 4, 14, 'amarillo', -.6, bevel=.5)
    ball(24, 20, 5, 'e_calida', 0)
    box(14, 8, 20, 5, 18, 'viga', -4, bevel=1.5)
    for k in (-1, 0, 1):
        tube((24 + 6 * k, 12, -6), (24 + 6 * k, 27, -6), .8, 'viga', 6)
    shoot('bollard', 0, 0, 48, 40)


# --- capa media: lo que sostiene al mapa
def tower(x, w, y0, y1, depth, mat='crema'):
    """Columna de destilacion con anillos, pasarelas y lamparas."""
    r = w / 2
    tube((x, y1, depth), (x, y0, depth), r, mat, 48)
    ball(x, y0, r, mat, depth, sz=.55)
    y = y0 + 40
    k = 0
    while y < y1 - 40:
        tube((x, y, depth), (x, y + 6, depth), r * 1.04, 'acero2', 48)
        if k % 2 == 0:
            box(x - r - 22, y + 14, w + 44, 5, w + 30, 'acero2', depth - r - 14)
            rail(x - r - 20, x + r + 20, y + 14, 'amarillo', depth - r - 14, 22)
            for s in (-1, 1):
                tube((x + s * (r + 18), y + 19, depth - r - 8), (x + s * r * .9, y + 50, depth - r * .6),
                     1.6, 'acero2', 6)
            cage_lamp(x + (r * .55 if k % 4 else -r * .55), y + 32, depth - r - 10, r=3.4)
        y += 92
        k += 1
    pipe([(x + r + 9, y0 + 30, depth), (x + r + 9, y1, depth)], 6, 'oxido')
    pipe([(x - r - 8, y0 + 80, depth), (x - r - 8, y1, depth)], 4, 'verde')
    # escalera marinera
    for s in (-5, 5):
        tube((x - r * .3 + s, y0, depth - r - 3), (x - r * .3 + s, y1, depth - r - 3), .9, 'acero', 6)
    q = y0 + 6
    while q < y1:
        tube((x - r * .3 - 5, q, depth - r - 3), (x - r * .3 + 5, q, depth - r - 3), .7, 'acero', 6)
        q += 9


def tank(x, w, y0, y1, depth, mat):
    r = w / 2
    tube((x, y1, depth), (x, y0, depth), r, mat, 64)
    tube((x, y0, depth), (x, y0 - r * .22, depth), r, mat, 64, r2=r * .3)
    for i in range(1, 5):
        y = y0 + (y1 - y0) * i / 5
        tube((x, y, depth), (x, y + 3, depth), r * 1.012, 'acero2', 64)
    tube((x, y0 - 2, depth), (x, y0 + 4, depth), r * 1.02, 'acero2', 64)
    rail(x - r, x + r, y0, 'acero', depth - 6, 20)
    # escalera helicoidal vista de frente
    n = int((y1 - y0) / 7)
    for i in range(n):
        a = -1.25 + 2.5 * i / n
        px = x + math.sin(a) * (r + 5)
        box(px - 6, y0 + i * 7, 12, 2.4, 9, 'acero2', depth - math.cos(a) * (r + 5) - 5, bevel=0)
        if i % 3 == 0:
            tube((px, y0 + i * 7, depth - math.cos(a) * (r + 8)), (px, y0 + i * 7 - 20, depth - math.cos(a) * (r + 8)),
                 .7, 'amarillo', 6)


def sphere_tank(x, y, r, depth):
    ball(x, y, r, 'crema', depth)
    tube((x - r * 1.03, y, depth), (x + r * 1.03, y, depth), .1, 'acero2', 4)
    tube((x, y - 3, depth), (x, y + 3, depth), r * 1.02, 'acero2', 64)
    for k in (-.8, -.35, .35, .8):
        tube((x + r * k, 1140, depth - r * .4), (x + r * k, y + r * math.sqrt(1 - k * k) * .5, depth - r * .4),
             5, 'acero2', 14)
    for a, b in ((-.8, -.35), (.35, .8)):
        tube((x + r * a, 1130, depth - r * .4), (x + r * b, y + r * .8, depth - r * .4), 1.6, 'acero2', 6)
        tube((x + r * b, 1130, depth - r * .4), (x + r * a, y + r * .8, depth - r * .4), 1.6, 'acero2', 6)


def valve(x, y, depth, r=11, mat='rojo'):
    bpy.ops.mesh.primitive_torus_add(major_radius=r * U, minor_radius=1.7 * U, major_segments=28,
                                     minor_segments=8, location=(x * U, depth * U, -y * U),
                                     rotation=(math.pi / 2, 0, 0))
    finish(bpy.context.object, mat, smooth=True)
    for i in range(3):
        a = math.pi * i / 3
        tube((x - math.cos(a) * r, y - math.sin(a) * r, depth), (x + math.cos(a) * r, y + math.sin(a) * r, depth),
             1.2, mat, 6)
    tube((x, y, depth - 2), (x, y, depth + 24), 2.6, 'acero2', 10)


def gauge(x, y, depth):
    tube((x, y, depth), (x, y, depth + 5), 7, 'acero2', 20)
    tube((x, y, depth - .6), (x, y, depth), 5.6, 'crema', 20)
    tube((x, y, depth - 1.4), (x + 3, y - 3, depth - 1.4), .7, 'rojo', 6)


def a_media():
    G = 1140
    P = {n: (x, y, w, h) for n, x, y, w, h in level()}

    # sostenes: columnas al piso para las bajas, tensores a la viga alta para las otras
    legs = {'Platform1': 26, 'Platform2': 22, 'Platform3': 30, 'Platform5': 22, 'Platform6': 26,
            'Platform4': 26, 'Platform14': 26}
    for n, w in legs.items():
        x, y, pw, ph = P[n]
        for sx in (x + 34, x + pw - 34):
            lattice(sx, y + ph, G, w, 'viga', 40)
        truss(x + 10, x + pw - 10, y + ph + 3, 22, 'viga', 36)
        for sx, s in ((x + 34, 1), (x + pw - 34, -1)):
            box(sx - w * .9, G - 10, w * 1.8, 10, 40, 'hormigon2', 30, bevel=2)
    for n in ('Platform7', 'Platform8', 'Platform9', 'Platform10', 'Platform11', 'Platform12',
              'Platform16', 'Platform17'):
        x, y, pw, ph = P[n]
        truss(x + 8, x + pw - 8, y + ph + 2, 18, 'viga', 36, 3.4)
        for sx in (x + 18, x + pw - 18):
            tube((sx, y + ph, 44), (sx, 74, 44), 2.2, 'acero', 8)
            box(sx - 6, y - 12, 12, 16, 8, 'acero2', 40)
            box(sx - 8, 66, 16, 14, 14, 'amarillo', 38)
    # el contenedor de goma cuelga de la grua y el bloque metalico pisa con patas
    x, y, pw, ph = P['Platform15']
    for sx in (x + 26, x + pw - 26):
        tube((sx, y, 44), (sx, 74, 44), 3, 'acero', 8)
        box(sx - 9, y - 16, 18, 18, 10, 'amarillo', 38)
        box(sx - 9, 66, 18, 14, 14, 'amarillo', 38)
    x, y, pw, ph = P['Platform13']
    for sx in (x + 22, x + pw / 2, x + pw - 22):
        box(sx - 8, y + ph, 16, G - y - ph, 20, 'viga', 20)
        box(sx - 14, G - 7, 28, 7, 26, 'hormigon', 16)

    # puente grua que corre todo el mapa
    truss(0, 3400, 26, 46, 'viga', 34, 6)
    for x in range(120, 3400, 560):
        lattice(x, 72, G, 34, 'acero2', 150, 5)
    # gancho
    for dx in (-5, 5):
        tube((1590 + dx, 72, 40), (1590 + dx, 330, 40), .9, 'acero', 6)
    box(1574, 330, 32, 26, 20, 'amarillo', 30, bevel=3)
    pipe([(1590, 356, 40), (1590, 374, 40), (1602, 384, 40), (1590, 394, 40), (1580, 386, 40)], 3, 'acero2', False)

    # heroes
    tower(1262, 150, 150, G, 290, 'crema')
    tower(2590, 130, 260, G, 290, 'verde')
    tower(1010, 84, 430, G, 330, 'acero')
    sphere_tank(214, 900, 150, 330)
    tank(1742, 300, 800, G, 330, 'acero')
    tank(2060, 220, 900, G, 300, 'oxido')
    tank(3010, 340, 860, G, 340, 'crema')
    tower(3300, 90, 420, G, 330, 'acero')

    # rack de canos a dos alturas, con codos que suben a las torres
    for i, (y, r, m) in enumerate(((1046, 9, 'oxido'), (1068, 7, 'verde'), (1088, 11, 'acero'))):
        pipe([(0, y), (3400, y)], r, m, depth=110 + i * 6)
    for x in range(60, 3400, 210):
        box(x, 1030, 9, G - 1030, 20, 'acero2', 100)
        box(x - 12, 1100, 33, 5, 30, 'acero2', 96)
    pipe([(420, 1046, 104), (420, 620, 104), (560, 620, 104), (560, 470, 104), (940, 470, 104)], 9, 'oxido')
    pipe([(800, 1068, 100), (800, 770, 100), (1000, 770, 100)], 7, 'verde')
    pipe([(1420, 700, 100), (1540, 700, 100), (1540, 1068, 100)], 7, 'verde')
    pipe([(1350, 470, 120), (1900, 470, 120), (1900, 860, 120)], 10, 'acero')
    pipe([(2010, 1046, 100), (2010, 560, 100), (2540, 560, 100)], 8, 'oxido')
    pipe([(2680, 640, 110), (3240, 640, 110)], 9, 'acero')
    for x, y in ((420, 840), (800, 900), (1540, 860), (1900, 640), (2010, 800), (660, 470), (1160, 1068),
                 (2300, 1046), (3000, 640)):
        valve(x, y, 82)
    for x, y in ((420, 780), (560, 540), (1540, 790), (1900, 560), (2010, 700)):
        gauge(x + 16, y, 88)
        tube((x, y, 100), (x + 16, y, 94), 1.6, 'acero2', 8)

    # pasarelas traseras
    for x0, x1, y in ((560, 940, 600), (1420, 1700, 600), (2090, 2520, 470), (60, 420, 560)):
        box(x0, y, x1 - x0, 7, 30, 'acero2', 170)
        rail(x0, x1, y, 'acero', 168)
        for x in (x0 + 20, x1 - 20):
            lattice(x, y + 7, G, 20, 'acero2', 175, 3.4)
    # tableros y tambores contra el piso
    for x in (610, 1390, 2330):
        box(x, 1062, 54, 78, 26, 'verde', 60, bevel=2)
        box(x + 6, 1070, 42, 26, 2, 'acero2', 58)
        for k, e in enumerate(('e_roja', 'e_calida', 'e_cian')):
            ball(x + 13 + k * 14, 1078, 2.6, e, 57)
        for k in range(4):
            box(x + 8, 1104 + k * 7, 38, 3, 2, 'negro', 58)
    for x, m in ((676, 'verde'), (704, 'acero'), (1960, 'oxido'), (150, 'verde'), (176, 'oxido'), (3140, 'acero')):
        tube((x, G, 60), (x, G - 36, 60), 13, m, 24)
        for k in (0, 12, 24, 35):
            tube((x, G - k, 60), (x, G - k - 1.6, 60), 13.8, m, 24)
    # cables que cuelgan entre estructuras
    for x0, y0, x1, y1, sag in ((60, 560, 560, 470, 70), (940, 470, 1190, 300, 60), (1340, 260, 1900, 470, 120),
                                (1900, 470, 2530, 330, 110), (2660, 400, 3260, 520, 130)):
        prev = None
        for i in range(25):
            t = i / 24
            p = (x0 + (x1 - x0) * t, y0 + (y1 - y0) * t + sag * 4 * t * (1 - t), 90)
            if prev:
                tube(prev, p, 1.3, 'negro', 6)
            prev = p
    # muro bajo del fondo
    for x in range(0, 3400, 100):
        box(x + 1, 1010, 98, 130, 10, 'hormigon2', 520, bevel=2)
    shoot('media', 0, 0, 3400, 1200, 40, 2.0)


# Donde arden los gases sobrantes; `refineria.gd` pone la llama en estas puntas.
ANTORCHAS = ((1380, 640), (2360, 560))


def a_lejos(name, seed, count, hmin, hmax, w, h):
    """Silueta de otra planta. El color lo pone el shader de niebla."""
    r = random.Random(seed)
    base = h
    x = -40
    while x < w + 60:
        k = r.random()
        H = r.uniform(hmin, hmax)
        if k < .34:
            ww = r.uniform(24, 60)
            tube((x, base, 100), (x, base - H, 100), ww / 2, 'acero', 28)
            ball(x, base - H, ww / 2, 'acero', 100, sz=.6)
            for i in range(1, int(H / 60)):
                box(x - ww / 2 - 7, base - i * 60, ww + 14, 3, 30, 'acero2', 60)
                if r.random() < .55:
                    ball(x + r.uniform(-ww / 2, ww / 2), base - i * 60 - 6, 2.1, 'e_calida', 50)
            step = ww + r.uniform(16, 60)
        elif k < .52:
            tube((x, base, 120), (x, base - H * 1.3, 120), 10, 'acero2', 18, r2=6)
            for q in (.6, .95):
                ball(x, base - H * 1.3 * q, 2.6, 'e_roja', 108)
            step = r.uniform(40, 90)
        elif k < .74:
            ww = r.uniform(90, 170)
            HH = H * .42
            lattice(x, base - HH * 1.9, base, 26, 'acero2', 120, 4)
            box(x, base - HH, ww, HH, 80, 'acero', 100)
            for i in range(int(ww // 16)):
                for j in range(int(HH // 20)):
                    if r.random() < .3:
                        box(x + 6 + i * 16, base - HH + 7 + j * 20, 7, 5, 2, 'e_calida', 98, bevel=0)
            step = ww + r.uniform(10, 50)
        elif k < .88:
            ww = r.uniform(70, 130)
            tube((x + ww / 2, base, 100), (x + ww / 2, base - H * .34, 100), ww / 2, 'acero', 36)
            rail(x, x + ww, base - H * .34, 'acero2', 60, 12)
            step = ww + r.uniform(10, 40)
        else:
            lattice(x + 20, base - H * .55, base, 18, 'acero2', 135, 3)
            lattice(x + 110, base - H * .55, base, 18, 'acero2', 135, 3)
            truss(x - 60, x + 150, base - H * .55, 20, 'acero2', 130, 3)
            pipe([(x - 60, base - H * .55 - 6, 130), (x + 150, base - H * .55 - 6, 130)], 5, 'acero', False)
            step = r.uniform(60, 120)
        x += step
    if name == 'lejos1':
        for fx, fh in ANTORCHAS:
            lattice(fx, base - fh + 30, base, 22, 'acero2', 90, 3)
            tube((fx, base, 90), (fx, base - fh, 90), 5, 'acero2', 14)
            ball(fx + 9, base - fh + 60, 2.6, 'e_roja', 80)
    shoot(name, 0, 0, w, h, 24, 1.6, normal=False)


ASSETS = {
    'deck_metal': a_deck_metal, 'deck_concreto': a_deck_concreto, 'deck_madera': a_deck_madera,
    'deck_goma': a_deck_goma, 'fill_metal': lambda: a_fill('metal'), 'fill_concreto': lambda: a_fill('concreto'),
    'fill_madera': lambda: a_fill('madera'), 'fill_goma': lambda: a_fill('goma'), 'ground': a_ground,
    'ladder': a_ladder, 'lamp': a_lamp, 'bollard': a_bollard, 'media': a_media,
    'lejos1': lambda: a_lejos('lejos1', 21, 0, 220, 520, 2700, 700),
    'lejos2': lambda: a_lejos('lejos2', 44, 0, 160, 430, 2200, 600),
}
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'personaje.py'),
          encoding='utf8') as fuente:
    exec(compile(fuente.read(), 'personaje.py', 'exec'))
ASSETS.update(PERSONAJE)
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'refineria_v2.py'),
          encoding='utf8') as fuente:
    exec(compile(fuente.read(), 'refineria_v2.py', 'exec'))
ASSETS.update(V2_ASSETS)

setup()
for n, f in ASSETS.items():
    if ONLY and n not in ONLY:
        continue
    reset()
    f()
