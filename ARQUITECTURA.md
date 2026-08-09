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
STATE_PROPERTIES  = [":position", ":velocity", ":on_ladder",           # rollback
                     ":has_jetpack", ":jetpack_fuel"]
SYNCED_PROPERTIES = [":health", ":kills", ":weapon_index",           # sin predicción
                     ":dead", ":respawn_tick"]
INPUT_PROPERTIES  = ["Input:movement", "Input:jump", "Input:up", "Input:crouch",
                     "Input:aim", "Input:shoot", "Input:reload", "Input:jetpack"]
INTERPOLATED_PROPERTIES = [":position"]                              # solo visual
```

**Posición y velocidad van por rollback.** El cliente las predice y netfox las
re-simula cuando llega una corrección.

**Vida, bajas y estado de muerte van por `StateSynchronizer`, sin rollback.** El
daño ocurre fuera de la simulación del tick: si fueran estado de rollback, la
re-simulación restauraría el valor grabado y borraría el impacto.

**El arma equipada también**, porque define daño, cadencia y alcance: si dos
peers no coincidieran, resolverían el mismo tiro distinto. Viaja el índice del
catálogo, no el arma entera.

**La recarga viaja como input**, no como pedido aparte, para que el servidor y el
cliente la vean arrancar en el mismo tick. Ver la sección de armas.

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

### El caño puede nacer adentro de una pared

El caño mide 34 px (pistola) a 42 (rifle) y el cuerpo 24 de centro a pies, así
que **disparando hacia abajo parado sobre una plataforma la bala nacía adentro
de la plataforma** — que son 24 px de espesor.

`intersect_ray` solo detecta superficies que el rayo *entra*, y desde adentro no
entra a ninguna: la bala salía por el otro lado como si la pared no existiera.
Se arregla con `hit_from_inside = true` en el raycast, más un recorte del origen
en `weapon.gd` para que no se dibuje un instante del lado equivocado.

El recorte siempre acerca el origen al tirador, así que no puede violar el
chequeo antitrampa de `_is_reconcilable`, que es un techo.

### El escenario lo resuelve cada peer; a los jugadores, solo el servidor

La diferencia no es de confianza sino de qué información hace falta. El
escenario es estático e idéntico en todas las máquinas, así que todos llegan a
la misma conclusión sin consultar a nadie — el mismo argumento por el que el
alcance máximo tampoco se avisa por red. Dónde estaba un jugador en el tick del
disparo, en cambio, solo lo sabe el servidor.

Durante un tiempo el impacto lo resolvía **solo** el servidor, y la bala del
cliente seguía volando hasta que llegaba el RPC de despawn: un RTT entero. A
50 ms y 900-1500 px/s son 45 a 75 px de bala metida adentro de la plataforma
antes de desaparecer.

Se sumaban dos cosas más, y hacían falta las tres:

- La bala moría donde arrancaba el tramo, no en la superficie: hasta 15 px de
  tiro corto.
- El rectángulo estaba **centrado** en la posición, así que 8 px de dibujo
  quedaban siempre por delante del punto de impacto. Ahora va anclado por la
  punta (de -16 a 0 en X), que además se lee mejor: un trazador que arrastra
  atrás parece rápido, uno centrado parece un objeto flotando.

`check_bullets.gd` simula la bala tick a tick y mide dónde termina el borde
delantero del dibujo.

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

> **Ojo con `get_fired_tick()` adentro de `_spawn()`.** netfox llama a `_spawn()`
> y *recién después* escribe `_fired_tick`, así que ahí adentro todavía devuelve
> el tick del disparo **anterior**. Los otros dos caminos que llegan a `_spawn()`
> —el pedido que recibe el servidor y la aceptación que reciben los demás peers—
> sí lo dejan puesto antes, así que el desfase lo sufría solo la bala local del
> que dispara: 12 ticks medidos con la pistola, que es exactamente su cadencia.
>
> Se veía como **la bala doblando en el aire**: salía con el ángulo viejo y, un
> RTT después, el `_reconcile()` de netfox la encimaba sobre la del servidor, que
> tenía el bueno. Local no se notaba porque ahí ese RTT es cero, y el primer
> disparo de la partida tampoco porque `_fired_tick` arranca en -1 y cae en el
> aim actual, que es correcto de casualidad.
>
> `weapon.gd` lo arregla pisando `_fired_tick` en su propio `fire()`, antes de
> delegar en el de netfox.

> El **origen** de la bala, en cambio, sigue saliendo de la posición actual del
> arma. Se probó sacarlo también del historial y los rechazos de reconciliación
> subieron de 2 a 65 por corrida. Está anotado en el código para que nadie lo
> reintente. `distance_threshold = 64` absorbe la diferencia.

---

## Armas: cargador, recarga y retroceso

Seis slots (teclas 1 a 6), cinco armas cargadas y el sexto libre. El arma en sí
no es una escena: es una entrada de datos en el catálogo de `weapons.gd`, que el
archivo de configuración puede pisar **sin recompilar**. Ver ahí por qué no es un
`PackedScene` por arma.

### Dónde vive el estado, y por qué el servidor sigue mandando

El cargador, la recarga y el retroceso están en dos objetos de aritmética pura
—`weapon_state.gd` y `weapon_recoil.gd`— que corren **en todas las máquinas a la
vez**, alimentados por el mismo input replicado y los mismos ticks de disparo.

Es el mismo argumento que ya justifica que cada peer resuelva solo el impacto
contra el escenario: todos tienen la misma información, así que todos llegan a la
misma conclusión sin mandarse nada. Y da lo que hace falta para que se sienta
bien: el contador de balas baja en el cuadro en que se aprieta el gatillo, no un
viaje de red después.

Eso **no** le quita autoridad al servidor. El que decide si una bala existe sigue
siendo él: `_can_fire()` consulta *su* cargador y *su* cadencia, así que un
cliente que se invente munición se come un `decline` y su bala desaparece de
todas las pantallas. La copia del cliente es predicción, exactamente igual que la
posición.

Para que las dos cuentas no queden separadas, el servidor le manda al dueño su
munición autoritativa cada medio segundo. **Se aplica solo si los dos coinciden
en cuál fue el último evento** (disparo o inicio de recarga): el servidor va un
viaje atrasado, y aplicar su número sin más haría que el contador saltara para
atrás en plena ráfaga, que se ve peor que estar corrido por una bala. Comparar el
último evento resuelve la pregunta de forma exacta en vez de estimar la latencia.

### Todo en ticks enteros

Cadencia y recarga se miden en ticks de red, nunca en segundos. Un float de
segundos acumulado tick a tick diverge entre dos máquinas; un entero no. A 60 Hz,
`RPM = 3600 / cooldown_ticks`.

El contador de cadencia es **por arma**, no uno solo. Con un contador compartido,
disparar el lanzacohetes, pasar a la pistola y volver salteaba su enfriamiento de
un segundo y medio. El cargador también es por arma, o alternar 1‑2‑1 sería una
recarga instantánea y gratis.

### La escopeta y el lanzacohetes, sin lógica propia

Las dos cosas que parecían pedir una clase por arma entran por datos:

**Perdigones.** Un disparo, un cargador descontado, un solo pedido al servidor.
Los otros siete perdigones se **derivan** del que ya viajó: su desvío sale del
tick del disparo y del peer que disparó, así que todas las máquinas arman
exactamente los mismos ocho sin mandarse nada. Con un `randf()` saldrían para
lados distintos en cada pantalla y el servidor resolvería impactos que el tirador
nunca vio.

**Explosión.** Reusa entera la resolución de impacto con compensación de lag que
ya tenía la bala: los rivales se rebobinan al mismo tick contra el que se resolvió
el choque, así el radio vale contra el mundo que el tirador tenía en pantalla.

> El daño directo y el de la onda se **suman y se aplican una sola vez**. Por
> separado, el primero de los dos podía matar al que se comió el cohete de lleno,
> y `respawn()` le devuelve la vida entera en el acto: el segundo golpe entraba
> contra una vida nueva, en la otra punta del mapa.

A diferencia del impacto contra el escenario, la explosión la anuncia el servidor
por RPC en vez de dibujarla cada peer. Puede haber estallado contra un jugador
que en la pantalla del cliente todavía no estaba ahí; dibujándola de las dos
formas se verían dos explosiones para el mismo cohete.

### El techo de vida del proyectil no puede ser una constante

Una bala se libera al agotar su alcance. El techo de vida en ticks existe aparte,
como red de seguridad: si algo la dejara quieta, la distancia recorrida dejaría
de crecer y el corte por alcance no llegaría nunca.

> **Costó una partida encontrarlo.** Ese techo estaba en 120 ticks fijos, un
> número sacado de las armas rápidas. El lanzacohetes va a 420 px/s, o sea 7 px
> por tick, y su alcance son 1200 px: necesita **171 ticks** y se moría a los
> 840 px. Y morir de viejo no explota ni hace daño, así que el cohete
> desaparecía en el aire sin dejar rastro. Ninguna de las otras armas se acercaba
> al techo —van al doble o al triple de velocidad—, así que el problema era
> invisible salvo con la única arma lenta del catálogo.

Ahora sale de la velocidad y el alcance del arma (`Weapons.lifetime_ticks`).
Importa que sea derivado y no un número más grande: las armas se configuran desde
un JSON, así que cualquiera puede inventar mañana un proyectil más lento todavía,
y con un techo fijo volvería a pasar lo mismo. `check_weapons.gd` lo comprueba
arma por arma.

Además, un proyectil explosivo **estalla al quedarse sin alcance** en vez de
apagarse solo. Un cohete que se desvanece a mitad de vuelo se lee como un error
del juego, no como un tiro que se quedó corto.

### Retroceso: mueve la bala, no el mouse

El cursor no se mueve, el aim replicado no cambia y la mira sigue donde el
jugador la puso. Lo único que produce el retroceso es un ángulo que se le suma a
la dirección del proyectil al crearlo.

**Se calcula en función del tick del disparo, nunca de "ahora".** El servidor
resuelve el disparo varios ticks después que el cliente; cualquier cuenta que
dependa del instante actual les daría ángulos distintos y la bala saldría para
dos lados. Es el mismo bug que ya está documentado más arriba para
`get_fired_tick()`, y se ve igual: la bala doblando en el aire.

Por eso hay dos métodos y no uno. `next()` contesta con qué desvío saldría el
disparo sin registrarlo —lo usa `_spawn()`, donde el servidor todavía puede
rechazar el tiro— y `punch()` lo registra, desde `_after_fire()`, que solo corre
cuando el disparo ya se dio por bueno. Acumular un tiro que no ocurrió correría
el patrón del servidor respecto del cliente.

> **Trampa medida.** Para que el retroceso crezca de verdad hace falta que la
> patada le gane a la recuperación entre dos disparos, o sea
> `recoil_kick > recoil_recovery * cooldown_ticks`. Con los primeros valores que
> puse, las cinco armas quedaban del lado equivocado y **ninguna acumulaba
> nada**: el retroceso "andaba" y simplemente disparaba siempre con el mismo
> desvío. Es un cero silencioso, y por eso `check_weapons.gd` lo comprueba arma
> por arma.

El desvío del arma se dibuja **solo en el brazo del arma**, no en la orientación
del cuerpo: apuntando casi recto arriba unos pocos grados deciden para qué lado
mira el personaje, y sin esa separación cada tiro hacia arriba lo daba vuelta.

### La recarga viaja como input

`Input:reload` va por el mismo canal que el movimiento y el disparo, no por un
RPC suelto. Es lo que hace que el servidor y el cliente vean el pedido **en el
mismo tick**: si llegara por otro camino, cada máquina arrancaría la recarga en
un tick distinto y terminarían con cargadores distintos.

Es un pedido sostenido y no un flanco. Apretar R de más no reinicia nada —el
estado ignora el pedido si ya está recargando o si el cargador está lleno— y con
la escopeta, que carga bala por bala, dejar la tecla apretada sigue metiendo
balas sin tener que zapatearla.

---

## Jetpack

Aparece cada 10-60 s en uno de los puntos previstos del mapa, se levanta pasando
por encima y se pierde al morir. Vuela mientras se sostenga W **en el aire**, con
un tanque que se mide en segundos de uso.

### Tecla propia, y por qué dejó de importar dónde estás

El acelerador es la barra espaciadora, no W. Mientras compartía tecla con el
salto había que decidir cuál ganaba, y la respuesta era "en el aire vuela, en el
piso salta". Con tecla propia esa pregunta desaparece: el jetpack anda apretado
—en el piso o en el aire— y se corta al soltar, y despegar desde el suelo es lo
que uno espera de un jetpack. W quedó solo para saltar y trepar.

Es además la única tecla que el panel de ajustes deja reasignar. Los controles
están fijos, pero esta todavía se está probando: alcanza con marcar la acción
como `tunable` en `Controls.ACTIONS` para que aparezca en F1, y lo que el jugador
elija se guarda y se le devuelve al arrancar sin revivir un esquema entero.

### Lo que fue tres cosas en la misma tecla

W ya hacía dos: saltar en el piso y trepar en una escalera. Ahora hace una
tercera, y lo único que las separa es dónde está el personaje —en una escalera
trepa, apoyado salta, en el aire vuela—. El empuje pide además la señal
**sostenida** (`up`), no el flanco, por el mismo motivo que trepar: dura mientras
la tecla esté apretada.

El empuje **reemplaza** a la gravedad mientras dura, no se le suma. Sumándolos, el
techo de velocidad dependería de cuánta gravedad hubiera configurada y mover uno
de los dos números movería el otro sin que se note.

La velocidad crece con `move_toward` hasta un techo en vez de fijarse de una: es
lo que hace que despegar se sienta como un empuje y no como un interruptor, y lo
que permite vuelos cortos y controlados. Y como `move_toward` parte de la
velocidad actual, empujar en plena caída la frena en vez de ignorarla.

### El pickup no se puede aplicar donde se decide

`has_jetpack` y `jetpack_fuel` van por **rollback**, como `on_ladder`: deciden si
hay gravedad o empuje, y si el cliente y el servidor no coincidieran para el mismo
tick, uno tendría al personaje volando y el otro cayéndose.

Eso trae la restricción de siempre: **no se pueden escribir desde afuera de la
simulación**. El que decide quién levantó el objeto es el servidor, y lo decide
fuera del tick; si escribiera el estado ahí, la próxima re-simulación restauraría
el valor viejo y el jetpack se perdería solo unos cuadros después de levantarlo.
Por eso se agenda en `_pickup_pending` y lo aplica `_rollback_tick`, el mismo
camino que ya usaba el respawn.

> `check_jetpack.gd` lo comprueba dejando correr el tick loop de verdad veinte
> cuadros después del pickup. Es la única forma de verlo: llamando
> `_rollback_tick` a mano el estado nunca llega al historial de netfox y la
> prueba pasa igual estando mal.

El objeto en el piso no se predice del lado del cliente a propósito. Un disparo
mal predicho cuesta una bala; un jetpack mal predicho se ve como que lo
levantaste y te lo sacaron. Se prefiere que aparezca en el HUD un viaje más tarde
y que sea cierto.

---

## Escaleras

Zonas verticales, **sin cuerpo de física**: por eso se puede pasar corriendo por
delante sin engancharse. Van pegadas al costado de la plataforma a la que llevan
y por fuera de su colisión, así que subiendo el cuerpo no roza el canto y arriba
alcanza con caminar hacia la plataforma para pararse encima.

Se resuelven con geometría contra `Rect2`, no con `Area2D`. No es una
preferencia: esto corre adentro de `_rollback_tick`, y una consulta al servidor
de física contesta con el resultado del último frame simulado, no del tick que se
está rehaciendo — el mismo problema que ya obligó a cambiar `is_on_floor()` por
`test_move()`.

`on_ladder` va en `STATE_PROPERTIES`, o sea **por rollback**, y no derivado como
el agachado. La diferencia es que decide si hay gravedad: si el cliente y el
servidor no coincidieran para el mismo tick, uno tendría al personaje trepando y
el otro cayéndose, y ninguna corrección posterior arregla dos trayectorias
distintas. El agachado solo cambia el alto de la caja y se autocorrige.

### W es subir y también saltar

Es el único punto donde dos acciones comparten tecla, y la regla que las separa
es geométrica: **W agarra solo si queda escalera por encima de la cabeza por más
de un cuerpo entero, y S solo si queda por debajo de los pies.**

Con eso, al pie de la escalera W sube y arriba de todo W salta como en cualquier
otro lado; en el piso S se agacha y arriba S baja. El margen no es decorativo:
sin él, parado sobre la plataforma de destino el borde superior de la zona queda
por encima de la cabeza y W volvía a pegar al personaje a la escalera en vez de
saltar. `check_ladders.gd` prueba los cuatro casos, que es donde se rompe si
alguien toca los márgenes.

El tope de arriba deja los pies **10 px por encima** de la superficie de destino,
no al ras: al soltarse hacia el costado el personaje cae mientras se desplaza, y
sin esa luz aterrizaba contra el canto de la plataforma en vez de encima.

### La misma tecla, dos señales

W tiene que hacer dos cosas con formas opuestas. Saltar necesita un **flanco**:
`jump` se arma con `is_action_just_pressed` y se consume en el gather, así
sostener la tecla no dispara un salto nuevo en cada aterrizaje, y apretarla un
poco antes de tocar el piso igual salta. Trepar necesita lo contrario: **dura
mientras la tecla esté apretada**, igual que agacharse.

Por eso hay dos propiedades de input sobre la misma tecla. Usar `jump` para
trepar hacía subir un tirón por pulsación —había que golpear W en vez de
sostenerla— mientras bajar con S fluía, porque `crouch` siempre fue sostenida.

> Ninguna prueba lo agarró porque todas escribían el input replicado directo y se
> salteaban `_gather()`, que es exactamente donde está la diferencia.
> `check_ladders.gd` ahora aprieta la tecla de verdad y mira las dos señales
> después de dos gathers seguidos.

### Recargar de a una no bloquea el arma

Una recarga bala por bala **se puede cortar disparando**, mientras haya al menos
una en la recámara; una recarga completa no. La diferencia no es caprichosa:
cargando de a una, cada bala queda cargada apenas entra, así que en cualquier
momento hay un arma lista en la mano. Una recarga completa es un cargador afuera,
y ahí no hay nada que disparar hasta que termine.

Es lo que hace que la escopeta se juegue distinto del resto: se rellena entre
tiro y tiro sin tener que elegir entre estar cargado o estar listo.

### Trepar no interrumpe nada

Se dispara igual desde la escalera. El brazo del arma sigue apuntando a donde
apunta el jugador y el de atrás se agarra de los travesaños, así que el personaje
queda sosteniéndose con una mano y tirando con la otra.

El ciclo de la animación sale de la **altura del personaje**, no de un reloj: así
todas las máquinas dibujan la misma pose para la misma posición sin replicar
nada, y parado en la escalera el ciclo se detiene solo.

---

## Muerte y reaparición

Al morir, el personaje queda **muerto y oculto** unos segundos
(`respawn_seconds`, 3 por defecto, ajustable en vivo con F1) y recién después
vuelve. Mientras espera no se lo dibuja, no se lo simula y las balas no le pegan.

### El teletransporte ocurre al morir, no al revivir

Parece al revés y es la parte que importa.

El respawn era instantáneo, y eso se veía como que el personaje **aparecía en
varios lugares de la pantalla** en unos pocos cuadros antes de asentarse. El
cuerpo cruzaba mil píxeles mientras se lo estaba dibujando, y encima de ese salto
se apilaban la corrección del servidor, la re-simulación del rollback y la
interpolación entre ticks, cada una mostrando una posición distinta.

Mover el cuerpo al morir lo resuelve de raíz: el salto pasa con el personaje
oculto y tiene los tres segundos de la espera para converger. Cuando se lo vuelve
a mostrar, hace rato que está donde tiene que estar.

Hacerlo al revés —quedarse en el lugar de la muerte y saltar al revivir— no
sirve, y no por gusto: `dead` viaja por `StateSynchronizer` y la posición por el
rollback, o sea **por dos canales distintos**. Un cliente puede enterarse de que
el personaje está vivo un par de cuadros antes de recibir su posición nueva, y lo
dibuja un instante en el lugar donde había muerto. Es el mismo parpadeo con otra
ropa.

> La cámara cuelga del dibujo y tiene suavizado, así que ese teletransporte la
> hacía barrer medio mapa. Mientras dura la espera se le anula el suavizado: el
> salto ocurre en un cuadro, tapado por el estallido de la muerte, y lo que queda
> es la cámara quieta mirando dónde vas a aparecer.

### Qué ve cada uno

La cuenta regresiva **solo la ve el que está esperando**. No hace falta filtrar
nada por red: se lee del personaje propio y de nadie más, igual que la mira y el
HUD del arma.

Viaja el **tick** en que vuelve, no los segundos que faltan. El reloj de
simulación es común a todas las máquinas, así que cada una saca la misma cuenta
sin que haya que ir actualizándola por red, y el número que se ve es exactamente
el que está usando el servidor para decidir.

Al volver, los cargadores se llenan solos. Lo hace cada máquina al ver la
transición de `dead`, sin un mensaje aparte.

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

En `scripts/correction_smoothing.gd`, aparte de `player.gd` porque es aritmética
pura y así `check_smoothing.gd` puede probarla en vez de reimplementarla.

| | |
|---|---|
| `SMOOTH_RATE = 14.0` | disuelve el desfasaje en ~200 ms |
| `SNAP_LIMIT = 320.0` | techo, en dos sentidos distintos |

El límite existe para no arrastrar el dibujo medio mapa en un respawn, que son
saltos de más de 1000 px. Estaba en 140 y **justo las correcciones más visibles
—las de ~200 px que produce una ráfaga de pérdida— quedaban afuera**.

`SNAP_LIMIT` acota **dos** cosas, y durante un tiempo acotó solo la primera:

1. Una corrección individual más grande no se disimula: se muestra el salto.
2. El desfasaje **acumulado** tampoco lo pasa.

Sin la segunda, las correcciones se sumaban. Llegan más rápido de lo que decae
el suavizado —a 60 Hz queda el 79% de un tick al siguiente— así que corrigiendo
todos los ticks el desfasaje tiende a **4,8 veces** el tamaño de cada una. Con
las de 193 px medidas sobre el WiFi real eso da **927 px** de dibujo atrasado, y
la cámara cuelga de `Visuals`, así que se va con él.

El síntoma no se parecía en nada a la causa: el personaje se veía **trabado
contra una plataforma**. El cuerpo simulado nunca dejó de moverse —las
colisiones y los tiros usaron siempre la posición buena—, pero lo que se veía
quedaba clavado. Aparecía al chocar de costado saltando porque ahí es donde
cliente y servidor más divergen: unos pocos píxeles deciden si enganchás el
borde o resbalás, y eso dispara la ráfaga.

### El anillo de historial no puede medir lo mismo que el rollback

`HISTORY_TICKS` en `player.gd` **tiene que ser estrictamente mayor** que
`netfox/rollback/history_limit`. Los dos estuvieron en 64, y eso era un bug.

Los índices salen de `posmod(tick, HISTORY_TICKS)`. Con los dos en 64, un
rollback que retrocede al límite hace que el tick más viejo caiga en el mismo
slot que el más nuevo. `_note_resimulation` compara el tick contra lo guardado
en su slot; al colisionar, ninguno de los dos encuentra su propio valor y **la
corrección no se detecta**. `_visual_error` no la absorbe y el dibujo pega el
salto entero, con el disimulo aparentemente encendido.

Lo peor es cuándo pasa: los rollbacks profundos son los que produce un pico de
jitter, o sea exactamente los que generan las correcciones grandes. Medido
contra Oracle con la maniobra `--ledge`, el dibujo saltaba **171 px** de un
cuadro al otro; con el anillo en 128, **11 px**.

Local no se reproduce nunca: sin jitter el rollback no pasa de 3-5 ticks.
`check_history.gd` lo cubre con aritmética, sin red.

### El dibujo no puede alcanzar al cuerpo a cualquier velocidad

El decaimiento exponencial arranca moviendo el dibujo a `error * SMOOTH_RATE`
px/s. Con errores chicos es imperceptible; con uno de 300 px —los que produce un
pico de jitter— son **4200 px/s**, diez veces la velocidad máxima del personaje.
El ojo no lee eso como "se acomoda", lo lee como un teletransporte.

`MAX_CATCHUP_SPEED = 900` (algo más del doble de la velocidad de caminata) le
pone techo. Un error de 300 px pasa de saltar a absorberse en 0,75 s.

El costo es real y está elegido a propósito: durante esos 0,75 s el dibujo
miente sobre dónde está el cuerpo. Se prefiere eso a un salto porque el cuerpo
simulado —el que resuelve tiros y colisiones— nunca dejó de estar en lo cierto.

### Las balas salen del caño dibujado, no del simulado

La bala nace en la posición simulada, porque es la que vale para resolver
impactos. Pero el personaje **no se dibuja ahí**: se dibuja corrido por
`_visual_error`. Sin compensarlo, la bala aparece despegada del caño tanto como
valga la corrección — hasta 300 px, que es lo que se ve como "las balas salen de
cualquier lado" y "doblan".

`Bullet.visual_offset` arranca con el mismo desfasaje que el tirador y decae
igual, así el tiro sale del caño que el jugador ve y converge a su trayectoria
real en los mismos ~200 ms. Mueve solo el nodo hijo que se dibuja: la simulación
no se entera.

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
