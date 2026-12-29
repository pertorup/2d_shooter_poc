"""El operario, sus armas y el jetpack. Lo ejecuta render_refineria.py, no se corre solo.

Cada parte se modela suelta, en la pose neutra de su articulacion: los miembros de
abajo cuelgan y los brazos apuntan a la derecha. Los origenes que se anotan aca son
los mismos que usa scripts/arte/figura.gd: si se mueve uno, se mueve el otro.

El material `equipo` es la parte que toma el color del jugador. En la pasada de
emision sale blanco, y pixelar.py lo separa en una capa aparte.
"""


def pieza(name, w, h):
    shoot(name, 0, 0, w, h, 96, 2.0)


def p_cabeza():                       # cuello en (12, 17)
    tube((12, 18, 0), (12, 13, 0), 3.2, 'tela', 16)
    ball(11.6, 9.6, 6.7, 'equipo', 0, sx=1.02, sz=.98)
    box(4.6, 9.4, 13, 2.2, 15, 'armadura', -7.5, bevel=.8)
    # visera ancha, mirando a la derecha
    box(11.5, 6.0, 8.2, 4.6, 12, 'negro', -6.8, bevel=1.4)
    box(12.8, 6.9, 7.2, 2.6, 12, 'vidrio', -7.6, bevel=.8)
    # respirador: es una refineria
    box(12.6, 11.2, 5.6, 4.8, 9, 'armadura', -5.5, bevel=1.4)
    tube((17.6, 13.6, -2), (20.4, 14.2, -2), 2.1, 'negro', 14)
    # auricular
    tube((8.6, 10.4, -8.4), (8.6, 10.4, -5), 2.5, 'armadura', 18)
    tube((8.6, 10.4, -8.9), (8.6, 10.4, -8), 1.2, 'negro', 14)
    pieza('p_cabeza', 24, 20)


def p_torso():                        # cuello en (18, 6), cintura en (18, 26)
    box(11, 17, 14, 10, 12, 'tela', -5, bevel=2.5)
    box(8.4, 7, 19.6, 12.5, 15, 'equipo', -7, bevel=3.4)
    box(13, 5, 10, 4, 12, 'tela', -6, bevel=1.6)
    # placa de pecho, arnes y mochila de radio
    box(17.6, 9.2, 9, 7.6, 3, 'armadura', -8.6, bevel=1.6)
    box(19.4, 11, 5.2, 1.4, 2, 'claro', -9.6, bevel=.3)
    box(12.2, 6.6, 3, 13.4, 2, 'cuero', -8.4, bevel=.6)
    box(6.4, 9.5, 4, 8.5, 9, 'armadura', -4, bevel=1.2)
    # cinturon con cartucheras
    box(9.6, 22.6, 17, 3.6, 14, 'cuero', -7, bevel=.8)
    box(10.4, 22.2, 4.6, 5.4, 3, 'armadura', -9, bevel=.9)
    box(20.8, 22.2, 4.6, 5.4, 3, 'armadura', -9, bevel=.9)
    box(16.2, 23, 3.4, 2.8, 2, 'claro', -8.6, bevel=.5)
    pieza('p_torso', 36, 34)


def p_brazo():                        # hombro en (6, 7), codo en (14.6, 7)
    tube((6, 7, 0), (14.6, 7, 0), 2.7, 'tela', 18, r2=2.4)
    ball(14.6, 7, 2.5, 'tela')
    ball(6.4, 6.4, 4.0, 'equipo', -1.5, sx=1.05)
    box(3.2, 8.2, 6.8, 1.5, 6, 'armadura', -5, bevel=.6)
    pieza('p_brazo', 20, 14)


def p_antebrazo():                    # codo en (5, 6), mano en (13.6, 6)
    tube((5, 6, 0), (11.5, 6, 0), 2.5, 'tela', 18, r2=2.0)
    box(5.6, 3.5, 5.6, 4.2, 5, 'armadura', -3.6, bevel=1.2)
    ball(13.4, 6, 2.5, 'cuero', -1, sx=1.1)
    box(10.6, 4, 1.6, 4, 5, 'negro', -3, bevel=.5)
    pieza('p_antebrazo', 20, 12)


def p_muslo():                        # cadera en (8, 5), rodilla en (8, 12.1)
    tube((8, 4.4, 0), (8, 12.1, 0), 3.4, 'tela', 20, r2=2.9)
    ball(8, 5, 3.4, 'tela')
    ball(8, 12.1, 2.9, 'tela')
    box(6.8, 4.4, 4.8, 5.4, 4, 'equipo', -4.2, bevel=1.5)
    pieza('p_muslo', 16, 18)


def p_pierna():                       # rodilla en (8, 5), tobillo en (8, 12.1)
    tube((8, 5, 0), (8, 12, 0), 2.8, 'tela', 20, r2=2.6)
    ball(9, 4.8, 2.9, 'armadura', -1.5)
    box(6.9, 6.2, 4.4, 4.4, 4, 'armadura', -3.6, bevel=1.1)
    box(5, 9.8, 6.4, 3.2, 7, 'cuero', -3.5, bevel=.9)
    pieza('p_pierna', 16, 18)


def p_pie():                          # tobillo en (5, 5); la suela llega a y=6.4
    box(2, 1.8, 6, 3.8, 7, 'cuero', -3.5, bevel=1.2)
    box(3, 3, 8, 2.6, 7, 'cuero', -3.6, bevel=1.1)
    box(1.8, 5.1, 9.6, 1.4, 8, 'negro', -4, bevel=.3)
    pieza('p_pie', 14, 9)


def p_jetpack():                      # centro en (15, 16)
    for x in (11, 19):
        tube((x, 8, 0), (x, 23, 0), 3.8, 'claro', 22)
        ball(x, 8, 3.8, 'claro', sz=.8)
        box(x - 4, 12, 8, 2, 8, 'naranja', -4.2, bevel=.4)
        box(x - 4, 19, 8, 1.6, 8, 'armadura', -4.2, bevel=.4)
        tube((x, 22, 0), (x, 27.5, 0), 1.9, 'negro', 16, r2=3.2)
    box(12.6, 9, 4.8, 13, 6, 'armadura', -3, bevel=1)
    ball(15, 12, 1.5, 'naranja', -3.4)
    pieza('p_jetpack', 30, 32)


# ---- armas. La mano de adelante esta en (24, 12); la de atras, unos 6 px antes.
# La boca del cano tiene que caer en 24 + sprite_size.x (ver weapons.gd).
def w_pistola():                      # largo 16
    box(17, 8.2, 22, 4.6, 5, 'claro', -2.5, bevel=.9)
    box(18, 12.2, 17, 2.4, 4, 'armadura', -2, bevel=.6)
    box(17.6, 13.4, 5, 7.2, 4, 'negro', -2, rot=.2, bevel=.9)
    box(18.6, 9, 1, 3, 2, 'negro', -3, bevel=.1)
    box(21, 9, 1, 3, 2, 'negro', -3, bevel=.1)
    box(26, 9.2, 5, 2, 2, 'negro', -3, bevel=.3)
    tube((38, 10.4, 0), (40, 10.4, 0), 1.6, 'negro', 14)
    box(36, 7, 1.6, 1.8, 2, 'naranja', -1, bevel=.2)
    pieza('w_pistola', 46, 28)


def w_smg():                          # largo 22
    box(8, 9.4, 9, 1.8, 3, 'armadura', -1.5, bevel=.4)
    box(7.6, 8.6, 2.4, 7.4, 4, 'negro', -2, bevel=.7)
    box(15, 7.6, 19, 6.4, 6, 'armadura', -3, bevel=1.1)
    box(17, 13, 4.2, 7, 4, 'negro', -2, rot=.2, bevel=.9)
    box(25.4, 13, 3.8, 9.4, 3.4, 'claro', -1.8, rot=-.08, bevel=.6)
    box(18, 9, 8, 1.7, 2, 'celeste', -3.8, bevel=.3)
    tube((34, 10.6, 0), (46, 10.6, 0), 2.4, 'negro', 16)
    tube((35.5, 10.6, 0), (37, 10.6, 0), 2.8, 'claro', 16)
    box(20, 5.6, 8, 2.2, 3, 'negro', -1.5, bevel=.5)
    pieza('w_smg', 52, 28)


def w_escopeta():                     # largo 26
    box(7, 10, 11, 6, 4.4, 'madera_a', -2.2, rot=-.14, bevel=1.4)
    box(6.4, 10.4, 1.8, 6.8, 4.6, 'negro', -2.3, rot=-.14, bevel=.4)
    box(15.5, 8, 12, 7, 5.4, 'claro', -2.7, bevel=1.2)
    box(18, 9.8, 6, 2.2, 2, 'negro', -3.4, bevel=.4)
    tube((26, 9.6, 0), (50, 9.6, 0), 2.1, 'armadura', 16)
    tube((26, 13.4, 0), (45, 13.4, 0), 1.7, 'negro', 16)
    box(27, 10.8, 12, 5.4, 5.6, 'madera_a', -2.8, bevel=1.4)
    for x in (29, 32, 35):
        box(x, 11.4, 1, 4.2, 1, 'negro', -3.2, bevel=.1)
    box(43.4, 7.4, 2, 8, 4, 'claro', -2, bevel=.5)
    pieza('w_escopeta', 56, 28)


def w_rifle():                        # largo 28
    box(7, 8.6, 10, 6, 4.4, 'oliva', -2.2, bevel=1.2)
    box(6.4, 8.4, 1.8, 7.6, 4.6, 'negro', -2.3, bevel=.4)
    box(15, 7.8, 16, 5.8, 5.4, 'armadura', -2.7, bevel=1)
    box(16.6, 13, 4, 6.4, 4, 'negro', -2, rot=.25, bevel=.8)
    box(23.4, 13, 4.4, 8, 3.6, 'negro', -1.8, rot=-.2, bevel=.7)
    box(29.6, 7.9, 12, 5.2, 5, 'oliva', -2.5, bevel=1.1)
    for x in (32, 35, 38):
        box(x, 9.4, 1.6, 1.6, 1, 'negro', -3, bevel=.2)
    tube((41, 10.2, 0), (52, 10.2, 0), 1.4, 'claro', 14)
    tube((48.6, 10.2, 0), (52, 10.2, 0), 2.1, 'negro', 14)
    # mira
    tube((18.6, 5, 0), (28.4, 5, 0), 1.9, 'negro', 16)
    tube((27.6, 5, 0), (29, 5, 0), 2.3, 'claro', 16)
    box(21, 6, 4, 2, 3, 'armadura', -1.5, bevel=.3)
    pieza('w_rifle', 58, 28)


def w_rocket():                       # largo 34
    tube((6, 10, 0), (54, 10, 0), 4.0, 'oliva', 26)
    tube((3.5, 10, 0), (8.5, 10, 0), 5.2, 'armadura', 26, r2=4.1)
    tube((51, 10, 0), (58, 10, 0), 4.2, 'armadura', 26, r2=5.0)
    tube((57.4, 10, 0), (58.1, 10, 0), 3.8, 'negro', 26)
    for x in (15, 40):
        tube((x, 10, 0), (x + 2, 10, 0), 4.5, 'negro', 26)
    box(44, 7.6, 3, 4.8, 2, 'naranja', -4.8, bevel=.3)
    box(17, 14, 4, 6.6, 4, 'negro', -2, rot=.2, bevel=.8)
    box(24, 14, 3.6, 5, 4, 'negro', -2, bevel=.8)
    box(22, 2.8, 9, 3.6, 5, 'armadura', -4, bevel=.9)
    box(29.6, 3.6, 2, 2, 3, 'vidrio', -4.6, bevel=.3)
    pieza('w_rocket', 64, 28)


PERSONAJE = {f.__name__: f for f in (
    p_cabeza, p_torso, p_brazo, p_antebrazo, p_muslo, p_pierna, p_pie, p_jetpack,
    w_pistola, w_smg, w_escopeta, w_rifle, w_rocket)}
