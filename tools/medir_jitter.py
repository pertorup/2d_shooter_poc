"""Mide el jitter del camino de red, sin el juego de por medio.

    python tools/medir_jitter.py

Por que existe
--------------
"El juego se siente mal" no es un dato, y el RTT que muestra el HUD tampoco
alcanza: mezcla el camino de red con lo que tarda el servidor en atender el
paquete. Esto mide **solo el camino**, con handshakes TCP que resuelve el kernel
de la instancia -- el proceso del juego no participa.

Y mide contra varios destinos a la vez, que es lo unico que contesta la pregunta
que importa: si el jitter aparece **tambien** contra un destino que no tiene nada
que ver con el servidor, el problema no es el servidor.

    destino              mediana     p90     p99     max   jitter
    Oracle (tu server)     47.6    64.9   170.9   178.8    131.2
    Cloudflare             27.6    81.2   134.7   167.0    139.4
    Google                 18.1    35.0    41.1    42.1     24.0

Esa corrida (2026-08-29, wifi) dice que no es el servidor: Cloudflare tiene el
mismo jitter y no comparte nada con Oracle salvo la conexion de casa.

Como usarlo
-----------
La medicion que falta hacer es la misma corrida **con cable** y compararla contra
una **con wifi**. Si con cable la columna `jitter` se derrumba, la respuesta esta.
Si no, hay que buscar rio arriba (el modem, el ISP).

Se usan handshakes TCP y no ICMP porque la instancia tiene ICMP cerrado: `ping`
no contesta y eso no quiere decir que este caida. El puerto 22 sirve porque lo
atiende sshd; abrir y cerrar la conexion sin autenticar no deja rastro en los
contadores de fail2ban.

Ojo con una trampa: la mediana sola no dice nada. Un juego online no se rompe por
la latencia de base -- 50 ms constantes se predicen y se disimulan sin problema.
Se rompe por la **diferencia** entre un paquete y el siguiente, que es lo que
mide la columna `jitter`, porque eso es lo que obliga a netfox a rehacer el
pasado. Medido en este proyecto: con el rollback en 5-7 ticks no hay ni una
correccion; con el rollback en 40-64 ticks aparecen correcciones de hasta 876 px.
"""

import socket
import statistics
import time

# El puerto tiene que estar atendido por algo que conteste rapido y que no sea el
# juego. 22 en la instancia (sshd) y 443 en los de referencia.
DESTINOS = [
    ("Oracle (tu server)", "163.176.123.113", 22),
    ("Cloudflare", "1.1.1.1", 443),
    ("Google", "8.8.8.8", 443),
]

MUESTRAS = 150

# Espaciado entre intentos. No baja de aca a proposito: midiendo mas seguido se
# mide la cola de salida de la placa de red y no la del camino.
PAUSA = 0.1

TIMEOUT = 3.0


def _un_handshake(host, port):
    """Milisegundos del handshake, o None si no llego."""
    arranque = time.perf_counter()
    sock = socket.socket()
    sock.settimeout(TIMEOUT)
    try:
        sock.connect((host, port))
        return (time.perf_counter() - arranque) * 1000
    except OSError:
        return None
    finally:
        sock.close()


def medir_intercalado(destinos, muestras=MUESTRAS):
    """Mide todos los destinos a la vez, rotando, y no uno despues del otro.

    [b]El orden importa y por poco me hace concluir cualquier cosa.[/b] Midiendo
    150 muestras seguidas de un destino y despues 150 del siguiente, cada uno ve
    quince segundos **distintos** de red. Dos corridas seguidas daban resultados
    opuestos sobre quien tenia mas jitter -- no porque cambiara el camino, sino
    porque a uno le tocaba el minuto tranquilo y al otro el minuto malo. Es el
    mismo error que el proyecto ya documenta con `input_delay`: varianza entre
    corridas mayor que la diferencia que se busca medir.

    Rotando, todos los destinos comparten las mismas condiciones y la
    comparacion entre columnas empieza a significar algo.
    """
    tiempos = {nombre: [] for nombre, _, _ in destinos}
    fallos = {nombre: 0 for nombre, _, _ in destinos}

    for _ in range(muestras):
        for nombre, host, port in destinos:
            medida = _un_handshake(host, port)
            if medida is None:
                fallos[nombre] += 1
            else:
                tiempos[nombre].append(medida)
        time.sleep(PAUSA)

    return tiempos, fallos


def percentil(ordenados, q):
    return ordenados[min(len(ordenados) - 1, int(len(ordenados) * q))]


def main():
    print("%d rondas, todos los destinos intercalados, una ronda cada %.0f ms\n"
          % (MUESTRAS, PAUSA * 1000))

    tiempos, fallos = medir_intercalado(DESTINOS)

    print("%-20s %7s %7s %7s %7s %8s %8s"
          % ("destino", "mediana", "p90", "p99", "max", "jitter", "fallos"))

    for nombre, _, _ in DESTINOS:
        muestras = sorted(tiempos[nombre])
        if not muestras:
            print("%-20s  sin respuesta (%d fallos)" % (nombre, fallos[nombre]))
            continue

        mediana = statistics.median(muestras)
        print("%-20s %6.1f  %6.1f  %6.1f  %6.1f  %7.1f  %6d"
              % (nombre, mediana, percentil(muestras, 0.90), percentil(muestras, 0.99),
                 muestras[-1], muestras[-1] - mediana, fallos[nombre]))

    print("\nLo que hay que mirar es la columna 'jitter', no la mediana.")
    print("Si el jitter de los de referencia acompana al de Oracle, no es el servidor.")
    print("Y una sola corrida no alcanza: correlo tres veces antes de concluir.")


if __name__ == "__main__":
    main()
