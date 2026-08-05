# Arquitectura del netcode

Cómo funciona la capa de red y por qué está hecha así. El estado operativo del
proyecto (servidor, deploy, pendientes) está en [CONTEXTO.md](CONTEXTO.md).

---

## Modelo

**Servidor autoritativo con predicción del cliente y reconciliación por
rollback**, sobre [netfox](https://github.com/foxssake/netfox).

El servidor es el único que decide. Los clientes mandan input, simulan
localmente para no esperar el viaje de ida y vuelta, y el servidor los corrige
cuando difieren. Un cliente modificado no puede moverse más rápido ni infligir
daño: lo único que aporta es su input, y va acotado.

El servidor puede correr **dedicado** (`--dedicated`), sin personaje propio. Es
el modo honesto para probar: nadie juega con 0 ms de ventaja y la compensación
de lag aplica por igual a todos.

### Tickrate

60 Hz (`netfox/time/tickrate`). Toda la simulación ocurre en ticks de red, no en
frames: dos máquinas con distinto framerate simulan idéntico.

---

## Reparto de estado

En `player.gd`, tres categorías con reglas distintas:

```gdscript
STATE_PROPERTIES      = [":position", ":velocity"]   # rollback
SYNCED_PROPERTIES     = [":health", ":kills"]        # sin predicción
INPUT_PROPERTIES      = ["Input:movement", "Input:jump", "Input:aim", "Input:shoot"]
INTERPOLATED_PROPERTIES = [":position"]              # solo visual
```

**Posición y velocidad van por rollback.** El cliente las predice y netfox las
re-simula cuando llega una corrección.

**Vida y bajas van por `StateSynchronizer`, sin rollback.** El daño ocurre fuera
de la simulación del tick: si fueran estado de rollback, la re-simulación
restauraría el valor grabado y borraría el impacto.

Esa distinción tiene una consecuencia práctica: **la posición no se puede
escribir desde afuera de la simulación**. Un `player.position = X` queda
revertido por la próxima corrección. Por eso el respawn se agenda en
`_respawn_to` y lo aplica `_rollback_tick`.

---

## Determinismo

Todo lo que corre dentro de `_rollback_tick()` tiene que dar el mismo resultado
con el mismo estado y el mismo input, o cliente y servidor divergen.

Dos trampas concretas que ya se resolvieron:

**`move_and_slide()` usa el delta de física del motor**, que no tiene por qué
coincidir con el tick de red. Se compensa con `NetworkTime.physics_factor`:

```gdscript
velocity *= NetworkTime.physics_factor
move_and_slide()
velocity /= NetworkTime.physics_factor
```

**`is_on_floor()` no es seguro bajo rollback.** Es estado interno que
`CharacterBody2D` deja escrito el último `move_and_slide()`, y el rollback no lo
restaura: al re-simular un tick pasado contesta con el resultado de otro tick.
Se reemplazó por `test_move()` con un sondeo de 2 px hacia abajo, que depende
solo de la transform y del mundo estático.

> Nota honesta: se midió el antes y el después de este cambio y **no dio
> diferencia** (44 vs 45 px de error). Se mantiene por corrección teórica, no
> porque haya resuelto algo. Podría importar con plataformas móviles o
> pendientes.

---

## Predicción del lado del servidor

```gdscript
_rollback.enable_prediction = true
```

**Este flag era el bug más grave del proyecto.** Viene en `false` por defecto en
netfox.

Un tick es "predicho" cuando el input de ese cliente todavía no llegó. Con
`enable_prediction = false`, el servidor **no simula al personaje** en esos
ticks: lo congela. Y como el input siempre viaja una latencia de ida, eso era
casi todos los ticks.

El síntoma era el servidor yendo un RTT atrasado y corrigiendo al cliente sin
parar — visible incluso saltando solo, sin nadie más conectado. El error de
predicción sobre el personaje propio pasó de **44 px promedio a 0,78 px** al
activarlo.

Con prediction activada el servidor repite el último input conocido, que es una
apuesta mucho mejor que congelar.

---

## Compensación de lag

Cada jugador guarda en un buffer circular dónde estuvo en los últimos 64 ticks
(~1 s). Cuando el servidor resuelve un disparo, rebobina a los rivales a ese
historial.

### Cuánto rebobinar: un RTT completo

Es el punto donde es fácil equivocarse por un factor de dos.

- El servidor manda el estado del tick `S`. Al cliente le llega un viaje después,
  así que en el momento `X` está viendo a los rivales como estaban en `X − L`.
- El cliente apunta a eso. Su pedido de disparo tarda otro viaje: llega al
  servidor en `X + L`.
- Cuando el servidor lo procesa, su reloj marca `X + L` y el tirador le apuntó a
  `X − L`. **Diferencia: 2L, un RTT completo.**

El RTT lo mide ENet **del lado del servidor** (`PEER_ROUND_TRIP_TIME`), no lo
declara el cliente. Si no, inflarlo sería la forma más fácil de hacer trampa.

### Techo de 30 ticks

`MAX_COMPENSATION_TICKS = 30` (0,5 s) es hasta qué ping el servidor le da la
razón al tirador. Sin ese límite, alguien con ping altísimo podría matar gente
que ya se movió hace rato — el clásico "me mataron desde atrás de la esquina".

### La bala nace en el pasado

Arranca con `compensation_tick = tick_actual − RTT` y se la adelanta hasta el
presente resolviendo **cada tick intermedio** contra el mundo de ese tick, así
un impacto ocurrido en ese hueco no se pierde. Después sigue como una bala
normal.

Efecto visible: las balas de otro jugador aparecen unos 45 px adelante de su
arma. Es correcto —ahí está realmente la bala— pero se nota.

### Impactos en dos vías

El escenario es estático y se resuelve con un raycast normal. Los jugadores se
testean a mano, con recorte de segmento contra rectángulo (Liang-Barsky) sobre
su hitbox **en el tick compensado**: es la única forma de resolver contra dónde
estaban entonces.

Para poder separarlos, los jugadores están en la capa de física 2 y el escenario
en la 1. Efecto secundario buscado: **los jugadores no colisionan entre sí**.

### Dirección del disparo

Sale de un historial de apuntado indexado por tick, no del aim actual. El
servidor resuelve el disparo varios ticks después de que ocurrió, y para
entonces el tirador ya cambió de dirección.

> El **origen** de la bala, en cambio, sigue saliendo de la posición actual del
> arma. Se probó sacarlo también del historial y los rechazos de reconciliación
> subieron de 2 a 65 por corrida. Está anotado en el código para que nadie lo
> reintente. `distance_threshold = 64` absorbe la diferencia.

---

## Disimulo de correcciones

Lo que netfox no trae y diferencia a un shooter comercial de uno que tironea.

netfox corrige de forma exacta e **instantánea**: recibe el estado, re-simula, y
el personaje aparece en la posición nueva en ese mismo cuadro. Correcto, pero
brutal a la vista.

Acá el cuerpo simulado se corrige igual de rápido —los tiros y las colisiones
usan la posición buena desde el primer instante— pero el **dibujo** se queda
donde estaba y alcanza al cuerpo en ~200 ms.

### Cómo

El nodo `Visuals` agrupa lo que se ve (cuerpo, barra de vida y **cámara**),
separado del `CharacterBody2D`. El `Weapon` queda afuera a propósito: es un
nodo de simulación y moverlo desplazaría el origen de las balas.

Al final de `_rollback_tick` se compara la posición del tick contra la que tenía
la vez anterior que se simuló. Si difiere, netfox lo está rehaciendo por una
corrección, y esa diferencia es exactamente el salto que vería el jugador. Se
guarda la del tick más alto —dentro de un mismo rollback se rehacen varios, pero
lo que se muestra es el último— y se absorbe en `Visuals.position`, que decae
exponencialmente a cero.

```
corrección inyectada de 60 px
offset del dibujo: -38, -24, -15, -9, -6, -4, -2, -1, -1, 0, 0
cuerpo simulado:   no se movió
```

### Constantes

| | |
|---|---|
| `SMOOTH_RATE = 14.0` | disuelve el desfasaje en ~200 ms |
| `SNAP_LIMIT = 320.0` | arriba de esto no se disimula |

El límite existe para no arrastrar el dibujo medio mapa en un respawn, que son
saltos de más de 1000 px. Estaba en 140 y **justo las correcciones más visibles
—las de ~200 px que produce una ráfaga de pérdida— quedaban afuera**.

### Orden de ejecución

`process_priority = 100` en el jugador. Su `_process` tiene que correr **después**
del `TickInterpolator` (prioridad 0), que escribe la posición interpolada del
cuadro. Sin eso, el desfasaje se aplica sobre el valor del cuadro anterior.

---

## Chequeo de versión

`scripts/version.gd` tiene un único `CURRENT`. Al conectar, el cliente declara
su versión; el servidor **no le da personaje** hasta que coincida.

Es server-authoritative a propósito: el spawn ocurre recién cuando el handshake
cierra. Si no coincide, el cliente recibe un rechazo con las dos versiones y
vuelve al menú.

Dos detalles que no son obvios:

- **Timeout de 5 s.** Un cliente viejo no conoce el handshake y no contesta
  nunca; sin plazo quedaría conectado ocupando lugar sin personaje.
- **El rechazo espera medio segundo antes de cortar.** Desconectando en el mismo
  frame, ENet puede no llegar a mandar el mensaje y el jugador se queda sin
  saber por qué lo echaron.

La razón de tener esto: una desincronización silenciosa entre builds distintos
es imposible de diagnosticar desde adentro de una partida. Un "actualizá el
cliente" explícito es infinitamente preferible.

---

## Flujo de un disparo

1. **Cliente**: `input.shoot` en el tick T. `weapon.fire()` crea la bala local al
   instante y pide permiso al servidor.
2. **Servidor**: valida tirador (`_can_peer_use`), cadencia (`_can_fire`) y
   distancia (`distance_threshold`).
3. **Servidor**: crea la bala con `compensation_tick = ahora − RTT` y dirección
   sacada del historial de apuntado del tick T.
4. **Servidor**: adelanta la bala hasta el presente, resolviendo cada tick contra
   los hitboxes rebobinados.
5. **Impacto**: `take_damage(DAMAGE, shooter)`. Si la vida llega a 0, se acredita
   la baja **antes** del respawn —`respawn()` resetea la vida y sin ese orden el
   mismo golpe podría contarse dos veces— y se avisa el despawn a todos.
6. **Sin impacto**: la bala se descarta sola al superar `MAX_RANGE` (900 px).
   Todos los peers acumulan la misma distancia y la descartan en el mismo tick,
   así que no hace falta avisar por red.

---

## Qué no está hecho

**Corrección por umbral.** Hoy se corrige siempre, por chica que sea la
diferencia. Los shooters comerciales ignoran errores por debajo de un umbral.
Es la otra mitad de lo que hace que Apex se sienta como se siente.

**Interpolación de entidades remotas con buffer.** Los rivales se muestran con
la predicción de netfox, no con un buffer de interpolación de retraso fijo.

**Reconexión.** Si se corta, el cliente vuelve al menú y hay que reconectar a
mano.

**Anti-cheat más allá de lo estructural.** El servidor valida input, cadencia y
distancia, pero no hay detección de patrones.
