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

Diez armas; con qué tecla sale cada una depende de dónde la lleve cada jugador. El arma en sí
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

**Ninguna explosión atraviesa una pared ni un piso.** Cohetes, granadas y tachos preguntan
lo mismo (`Blast.reaches`), a personas y a tachos: un cohete contra la panza de una
plataforma no lastima al de arriba, ni hace saltar el tacho que tiene al lado. Lo comprueba
`check_explosiones.gd`.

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

### La recarga se ve sin replicar animación

La recarga es una **coreografía derivada** (`reload_choreography.gd`): cada arma
declara un estilo —`pistol`, `smg`, `rifle`, `shell`, `tube`— que es una lista de
instantes con nombre (cargador afuera, cargador adentro, palmada, cerrojo,
bombeo) y una pose asociada. El rig muestrea esa lista con el progreso de la
etapa en curso y de ahí sale cuánto baja el caño, cuánto se acerca el arma al
cuerpo y adónde va la mano de apoyo.

Lo importante es de dónde sale el progreso: de `WeaponState`, que ya avanza de a
ticks enteros en todas las máquinas con el mismo input replicado. **No viaja un
solo dato de animación**, y sin embargo la recarga de un rival se ve igual en
todas las pantallas. Es exactamente el mismo argumento que la locomoción, y por
eso la coreografía es aritmética pura en su propio archivo: se prueba en headless
(`check_reload.gd`) en vez de mirarla y opinar.

Dos relojes, y no es redundancia. El de la simulación es autoritativo y va por
tick; el del rig es local y va por cuadro, porque una pose que se actualiza 60
veces por segundo se ve a escalones a 144 Hz y los golpes secos duran menos que
dos ticks. El tick corrige al cuadro hacia arriba y nunca lo hace retroceder:
retroceder repetiría un golpe ya avisado, y un golpe avisado dos veces son dos
cargadores cayendo de una sola recarga.

El peso de la pose sube y baja en vez de prenderse y apagarse. Es lo que hace
falta porque disparar **corta** la recarga en el mismo tick (`note_fire`), así
que con la escopeta el arma pasa de estar abajo cargando a tener que estar en la
mira de un cuadro al otro: con un peso que decae, el personaje la levanta en un
instante corto pero visible.

Nada de esto toca la simulación. El estilo, cuánto se hunde el arma y si tira un
cargador al piso son campos del catálogo como cualquier otro, ajustables desde
`game_config.json` sin recompilar, y cambiarlos no cambia cuánto tarda una
recarga ni cuántas balas entran.

### Dos recargas por arma: táctica y en seco

Cada estilo puede tener variantes, y se eligen por sufijo: `_empty` cuando el
arma se quedó sin balas, `_last` para la última etapa de las que cargan de a una.
Si la variante no está declarada se usa el estilo base, así que un arma que no
distingue no necesita decir nada — el lanzacohetes tiene cargador de una sola
bala, toda recarga es en seco y la distinción no significa nada para él.

La diferencia concreta es **montar el arma**: la corredera de la pistola y el
cerrojo de la SMG y el rifle existen solo si el arma quedó trabada. Antes estaban
en todas las recargas, que es incorrecto —si nunca se trabó no hay nada que
montar— y además desperdiciaba la única oportunidad de que la misma arma se
sintiera distinta según cómo llegaste a la recarga.

No hace falta recordar si el cargador estaba vacío al empezar, y vale la pena
anotar por qué: una recarga completa no toca el cargador hasta que termina y no se
puede interrumpir disparando, así que mientras dura, la munición que se ve es la
que había al arrancar. `state.ammo() <= 0` **ahora** responde la pregunta de
**antes**.

Quién elige la coreografía es el personaje y no el rig. La decisión depende de la
munición y el rig no mira el cargador: mira poses. Recibe el estilo ya elegido.

### La recarga táctica es más rápida, y por eso es una decisión

`reload_ticks` es lo que tarda una recarga **en seco** y `reload_ticks_tactical`
lo que tarda la misma recarga hecha con bala en recámara: 25% menos en las tres
armas de cargador (pistola 0,80 → 0,60 s; SMG 1,20 → 0,90; rifle 1,40 → 1,03).
En 0 no hay distinción, y las armas que cargan de a una la ignoran — cada
cartucho tarda lo que tarda y no hay un cerrojo que montar una vez al final.

El sentido de que el número base sea el de en seco, y no al revés, es que
**ninguna arma quedó peor que antes**: los tiempos que estaban balanceados siguen
siendo los que se pagan al quedarse sin balas, y lo nuevo es la rebaja por
recargar temprano. Un cambio de balance que solo agrega un premio es mucho más
fácil de evaluar que uno que mueve las dos puntas a la vez.

Esto sí es simulación: la duración entra en `reload_ends`, que es lo que decide en
qué tick vuelve a haber un arma cargada, y tiene que dar lo mismo en el cliente y
en el servidor. Dio gratis, igual que la variante visual: la duración **se deriva**
de `ammo() <= 0` en vez de guardarse, porque una recarga completa no toca el
cargador hasta terminar y no se puede interrumpir disparando. No hay un campo más
que sincronizar, y `WeaponState` sigue siendo aritmética pura sin estado nuevo.

Un detalle que costó un chequeo: `reload_progress` tiene que medir contra la
duración de la etapa que está corriendo. Midiendo contra `reload_ticks`, una
recarga táctica arrancaba la barra por la mitad y la animación llegaba tarde a su
último golpe.

### El cohete iba a la velocidad exacta del jugador

`bullet_speed` del lanzacohetes era 420 y `player.speed` es 420. Un jugador que huía
en línea recta viajaba **a la par** del cohete: a media distancia el arma no podía
pegarle a nadie que estuviera corriendo, y el proyectil moría de alcance justo detrás
de su blanco. Ahora son 850, poco más del doble de lo que corre un personaje.

Sigue siendo el proyectil más lento del catálogo —la mitad que la pistola— así que
sigue siendo esquivable **de costado**, que es lo que el arma quiere ser. Lo que ya no
se puede es escaparle de frente, que no era un diseño sino una coincidencia numérica.

### El golpe se siente en la cámara

Los instantes con una pieza metálica llegando al final de su recorrido —`mag_in`,
`slap`, `slide`, `bolt`, `shell_in`, `pump_forward`, `tube_seat`— piden un temblor
corto (`resources/shake_reload.tres`: 1,2 px, 90 ms). Los que son solo movimiento
de la mano no piden nada: si temblaran todos, el temblor dejaría de marcar nada.

Se le pide **a la cámara que está mirando** y se atenúa por distancia, igual que
la explosión. Eso resuelve solo lo que parecía necesitar un "¿este personaje soy
yo?": la recarga propia ocurre donde está la cámara y se siente entera, la de un
rival a doscientos píxeles no se siente. No hay una línea que pregunte de quién es
el personaje, y el día que haya cámara de espectador funciona sin tocarla.

La mira hace la otra mitad: se abre 10 px y se apaga mientras el arma no esté
lista, sumándose a lo que ya muestra del cono. Abre rápido y cierra lento, con las
mismas proporciones que la pose del rig — si cerrara a la misma velocidad que
abre, diría "listo" antes de que el personaje termine de levantar el arma.

Y el HUD dice el costo en vez de explicar la mecánica: debajo del cargador aparece
`R · 0,60 s` —el tiempo que tardaría recargar **ahora**— y ese número empeora a
`R · 0,80 s` cuando te quedaste en seco. Es la forma de enseñar la recarga táctica
sin un cartel: un número que cambia enseña por contraste, un tutorial es ruido
permanente.

### El sonido: un archivo por evento, y nada más

`weapon_audio.gd` indexa el banco por nombre: el golpe `mag_in` de la recarga suena
`res://audio/reload/mag_in.wav` y el disparo de la pistola suena
`res://audio/shot/pistola_fire.wav`. Esa es toda la convención. Reemplazar un sonido es
reemplazar el archivo — no hay tabla que actualizar, escena que reimportar ni
código que tocar— y un golpe sin archivo simplemente no suena, así que agregar un
golpe a la coreografía no rompe nada y borrar un `.wav` es una decisión válida.

**Un sonido que suena no es lo mismo que un sonido que se escucha.** La primera
versión de los placeholders tenía 14-35 ms de cuerpo audible y -20 dB de RMS: el
sistema funcionaba entero —los golpes salían, los streams cargaban, `playing` era
true— y en la práctica no se oía nada. Un golpe mecánico necesita dos cosas que la
intuición no da: **estructura temporal** (un cargador que entra son tres eventos
separados por milisegundos, no uno) y **saturación**, porque un transitorio tiene un
factor de cresta enorme y al normalizarlo contra el techo queda con una energía
ridícula. Los archivos de hoy tienen 60-200 ms de cuerpo y -12 a -15 dB de RMS, y el
nivel medido en la salida es -17,6 dBFS de pico. Si alguien reemplaza estos
placeholders, esos son los números a igualar.

**Los disparos, las explosiones y los impactos son grabaciones reales**, CC0, editadas por capas con
`tools/make_audio_grabado.py`: la toma seca, la misma a media velocidad para el peso, y
una cola corta. El origen de cada una está en `audio/FUENTES.md`. Cada arma tiene varias
tomas (`rifle_fire.wav`, `rifle_fire_2.wav`...) y el banco nunca repite la misma dos
veces seguidas: con una grabación real, el archivo repetido se reconoce enseguida.

**El jetpack es un estado con dos bordes**: encendido, loop de seis segundos y apagado.
El loop se sintetiza en el espectro, así que es circular y no tiene costura, y su
turbulencia es ruido lento en vez de un seno, porque un temblor con periodo suena a
máquina de juguete.

**Master termina en un limitador** (`default_bus_layout.tres`). Una explosión encima de
cuatro armas suma por arriba de 0 dBFS, y sin él eso recorta en la placa.

**La recarga y los pasos siguen siendo placeholders sintetizados**
(`tools/make_audio_placeholders.py`, sin dependencias y reproducible). Están
porque el sistema entero se puede ajustar con ellos —los tiempos, la mezcla, las
distancias— en vez de esperar a los assets buenos; y están sintetizados en vez de
mudos porque un `AudioStreamPlayer` sin stream es peor que nada: parece que está
hecho. Su destino es que alguien los tire.

**La recarga comparte samples; el disparo no.** El tono se deriva del largo del
sprite del arma —el mismo dato que ya escala el fogonazo y el salto del casquillo—
así que el cerrojo de la pistola suena chico y el del lanzacohetes grande sin
grabar catorce sonidos por arma. No es un truco: un mecanismo más grande suena más
grave.

Pero el disparo es donde ese truco no alcanza: **una escopeta no es una pistola en
grave**, es otra cosa —mucho más cuerpo, mucha más cola, mucho menos filo—. El
disparo es el sonido identitario de un arma, así que lleva archivo propio
(`<id>_fire.wav`), y un arma con archivo propio se reproduce a tono natural: bajarle
el tono a algo grabado para esa arma sería aplicar dos veces la misma idea. El
mecanismo de "archivo del arma, y si no el general" ya estaba en el banco desde el
primer día, esperando justo esto.

Encima de todo va una desafinación del 3% por reproducción, sin la cual la escopeta
delata todo: seis cartuchos con el mismo sample idéntico no suenan a seis cartuchos,
suenan a un archivo repitiéndose. Con un arma automática a 900 RPM es peor todavía.

**El disparo y la recarga no se mezclan igual, y la diferencia es de juego.** Un
disparo llega a 2200 px porque saber que hay un tiroteo en otro lado es información
táctica; una recarga muere a 700 px porque si se escuchara igual de lejos, con la
partida llena habría cinco sonando encima y ninguna diría nada.

Es posicional (`AudioStreamPlayer2D`) y suena para todos los personajes: escuchar que el de al lado está recargando
es la mejor información del tiroteo, porque llega sin tener que estar mirándolo. Un
servidor dedicado no carga un solo byte — los archivos se cargan la primera vez que
se piden y quien pide es una señal que solo se conecta en un proceso que dibuja.

### "¿Hay pantalla?" no es "¿hay alguien mirando?"

Nueve guardias distintas preguntaban `DisplayServer.get_name() == "headless"` para
decidir si dibujar, tirar casquillos o hacer sonar algo. Es la pregunta equivocada:
**un servidor dedicado arrancado sin `--headless` tiene pantalla y no tiene a nadie**,
así que pasaba todas esas guardias y se ponía a resolver poses con IK, tirar
casquillos, castear rayos de pisada y crear nodos de audio para los seis jugadores de
la partida. Medido en esa configuración: 26 nodos de audio en 14 segundos, más el
`_process` completo del rig por jugador y por cuadro.

En esta máquina eso no se nota. En la instancia donde corre el servidor —una
E2.1.Micro burstable a la que el hipervisor le saca hasta el 75% de la CPU bajo carga
sostenida— es exactamente la clase de costo que separa llegar a los 60 ticks de no
llegar, y no llegar se ve como personajes entrecortados y balas que doblan, sin un
solo error en el log.

Ahora la pregunta está en un solo lugar, [Presentation], y es la correcta: headless
**o** `--dedicated`. Se le pregunta a la línea de comandos y no a un estado del juego
porque lo consultan cosas que corren antes, después y fuera de `Game` —el banco de
sonido es estático, el rig se inicializa solo—, y la línea de comandos es la misma en
el primer cuadro que en el último.

Lo importante de fondo: el comando documentado para la nube lleva `--headless`, pero
eso vive en un archivo de systemd **en el servidor**, fuera de este repo y de todo
chequeo. Un juego no puede depender de que una bandera esté puesta en un archivo que
nadie mira.

### Un interruptor para poder bisecar en producción

`--sin-efectos` en el cliente apaga **toda** la capa que agregó el sonido y la
recarga —audio entero, pisadas, animación de recarga, cargador que cae, temblor de
los golpes, fuego del jetpack— y deja intacto todo lo anterior: fogonazo, casquillo,
explosión, pose de carrera.

Existe por una razón concreta: cuando algo se rompe **solo en red** después de un
deploy, lo más caro no es arreglarlo, es no saber en qué mitad buscar. Bisecar en
producción son dos exportaciones y dos reinicios del servicio, y el cliente tiene
que coincidir en versión con el servidor. Con esto, el mismo binario corre con y sin
la capa nueva:

```
PlatformerTest.exe -- --client <ip> --sin-efectos
```

Si el problema sigue, la capa nueva está exonerada y hay que buscar en la
simulación o en el servidor. Si desaparece, está acotado a seis puntos de entrada.
Es una bandera de diagnóstico y no una opción del juego, y por eso no está en
`game_config.json`: nadie querría jugar así.

### El ritmo del servidor va en el log

`netcheck` ahora imprime `ritmo 59.9/60` y, si el regulador bajó el cupo,
`cupo_bots=N`. El regulador ya medía el ritmo cada dos segundos, pero solo hablaba
cuando bajaba el cupo: un servidor oscilando entre 54 y 58 ticks/s —que es donde el
juego se siente peor, porque se atrasa del reloj compartido sin que nadie saque
bots— no dejaba ni una línea. "El juego anda mal" no es un dato; `ritmo 55.2/60` sí.

### El escenario tiene materiales, y el sonido los usa

`surface.gd` es la única definición de qué material tiene cada superficie, y la
consultan dos cosas que tienen que coincidir: **la bala que pega contra una chapa y
el pie que la pisa**. Si cada una lo decidiera por su lado, se irían separando en el
primer cambio de nivel.

El material se declara en la escena, con una metadata `surface` en el cuerpo
(Inspector → Node → Metadata). Un cuerpo sin metadata es concreto, así que el
escenario funciona completo sin tocar nada y tipificarlo es gradual. Se eligió
metadata y no capas de física porque las capas deciden **con qué choca** cada cosa
—hay 32 y ya están repartidas— y esto no cambia con qué choca nada.

Hay cuatro: concreto, metal (+2 dB, el más delator), madera (-2 dB) y **goma
(-11 dB)**, que es el material sigiloso. Ese número es grande a propósito: -11 dB es
alrededor de un tercio del volumen percibido, o sea que pisar goma no es "un poco más
silencioso" sino acercarse sin que te escuchen. Un material sigiloso que resta 3 dB
no cambia ninguna decisión, y entonces no es un material, es decoración.

**Y por eso mismo se ve.** Cada bloque corre su color hacia el de su material con
`Surface.tinted`, en su propio `_draw`. Un rincón donde los pasos casi no suenan
tiene que poder reconocerse **antes** de pisarlo: un material sigiloso invisible no
es una mecánica, es una trampa. Como el teñido pasa por el dibujo y no por una
pasada al arrancar la partida, el material se ve también mientras se diseña el
mapa. Es una decisión de diseño y se apaga poniendo `TINT_STRENGTH` en 0 — el
sonido sigue funcionando igual.

### El escenario también tapa el sonido

Hasta acá un disparo llegaba igual de claro a través de una pared que por un pasillo
abierto: lo único que contaba era la distancia, así que la forma del mapa no
cambiaba nada de lo que se escucha. `WeaponAudio.occlusion` tira rayos del oyente
—la cámara encendida— al lugar del sonido y mide qué fracción del camino tiene
escenario adelante; con el camino tapado del todo el sonido pierde 11 dB.

Es la contraparte de la sombra: **el mismo bloque que te esconde, te tapa.** Y es lo
que convierte a la geometría en información: la diferencia entre un tiroteo que llega
limpio y uno que llega apagado dice dónde está el otro sin verlo.

**Son tres rayos y no uno, porque uno es una llave de luz.** Con una sola consulta el
sonido se apaga y se prende de golpe cuando alguien asoma en una esquina, y ese salto
se escucha como un error. Los tres van separados perpendicularmente a la línea
oyente-sonido —medio cuerpo— así que asomarse pasa por estados intermedios.

**La penalización vertical y la oclusión no se suman: se toma la más fuerte.** Miden
el mismo fenómeno, que haya algo macizo en el medio, y sumarlas contaría dos veces
una sola pared. La vertical era la estimación a ciegas: suponía que una diferencia de
altura implica un piso de hormigón, que era lo único que se podía suponer sin
consultar el escenario. Tomar el mínimo hace que la nueva solo pueda corregir donde
la vieja no veía —el plano horizontal— y que nada suene más tapado que antes.

Efecto lateral y deseado: un hueco vertical abierto ahora se escucha claro. No hay
piso en el medio, y la penalización vertical sola lo apagaba igual.

Nada de esto viaja por la red. Se mide desde la cámara de cada máquina, un servidor
dedicado no tiene ninguna y ahí devuelve cero sin consultar la física. Lo comprueba
`check_hearing.gd`, que es la prueba que separa "suena" de "suena distinto según
dónde estés": si la oclusión diera cero con una pared en el medio, la mecánica no
existiría por más que el banco de sonidos midiera perfecto.

**Las balas contra un cuerpo no suenan, y no hay un `if` que lo diga.** El impacto
contra el escenario y el impacto contra un jugador son dos ramas distintas de
`Bullet._resolve_hit`; el sonido está en la del escenario. La ausencia sale de la
estructura, no de una excepción que alguien pueda borrar sin darse cuenta.

**La explosión es el único sonido que no consulta el material.** Pegue en chapa, en
madera o en el aire, el lanzacohetes suena a explosión — y por eso un proyectil
explosivo se saltea el sonido de impacto, que además quedaría tapado.

### La espacialidad tiene dos ejes, no uno

Todo sonido es un `AudioStreamPlayer2D` con su alcance, así que la distancia ya
atenúa. Pero **AudioStreamPlayer2D trata igual 300 px al costado que 300 px abajo**,
y no es lo mismo: entre dos pisos hay una plataforma de hormigón. Sin eso, un
tiroteo en la planta baja se escucha como si estuviera al lado y deja de servir para
ubicarlo.

De ahí `VERTICAL_DB_PER_100PX`: 2,2 dB por cada 100 px de diferencia de altura con
el centro de la cámara, hasta 14. Se calcula una vez al nacer el sonido —son 200 ms,
no una sirena— **salvo en los loops, que lo recalculan por cuadro**, porque lo que
hace un jetpack es justamente cambiar de altura: calculado una sola vez, alguien que
despega al lado tuyo se seguiría escuchando igual de cerca treinta metros arriba.

Los alcances están escalonados por lo que cada sonido informa: disparo 2200 px
(saber que hay un tiroteo en otro lado es táctico), explosión 2800, impacto 1200,
recarga 700, **paso 420**.

### Los pasos salen del ciclo de paso, no de un reloj

`PlayerRig.footstep` se emite cuando la fase del ciclo cruza 0 o 0,5, que son los dos
momentos de doble apoyo —cuándo un pie está efectivamente apoyado—. Un temporizador
aparte se desfasaría del dibujo en cuanto el personaje acelera o frena, y se
escucharía la pisada separada de la pierna. Y como la fase se integra de la velocidad
replicada, ocurre en el mismo instante en todas las máquinas sin replicar nada.

Son débiles a propósito, y la contención va en tres lugares en vez de uno: los
samples son cortos y sin cola, la categoría los reproduce 13 dB por debajo, y su
alcance es un tercio del de un disparo. Con seis jugadores corriendo, cualquiera de
los tres flojo convierte la partida en un redoble.

### El jetpack es el único sonido que es un estado

Los demás son eventos: nacen, suenan 200 ms y se liberan. La combustión dura lo que
dure el vuelo, así que no pasa por `WeaponAudio.play` — tiene su propio
`AudioStreamPlayer2D` en el rig, con un loop y fundidos asimétricos (prende en 60 ms
porque se abre una válvula, se apaga en 220 porque queda gas quemándose).

**Y ahí aparecieron dos bugs que vale documentar, porque los dos se veían igual
desde afuera: el jetpack no suena.**

El primero: el arranque estaba escrito `if not _fire.playing: _fire.play()`, que
parece lo obvio. Godot suelta la voz de una fuente 2D que quedó fuera de
`max_distance`, así que `playing` vuelve false sola y eso relanzaba el loop **en cada
cuadro** —1639 veces en quince segundos, medido—, lo que en cuanto alguien se
acercaba se escuchaba como un fuego tartamudo. `playing` describe si hay una voz
asignada; lo que hacía falta saber es si el jetpack está prendido.

El segundo apareció justo por arreglar el primero, y es el más instructivo: llevando
el estado aparte, el arranque ocurre **una sola vez**… y el stream no loopeaba, así
que a los 1,55 s terminaba y no volvía nunca. Silencio permanente en vez de
tartamudeo. La causa: a un `AudioStreamWAV` importado con el bucle apagado no le
alcanza con `loop_mode = LOOP_FORWARD`, porque además viene con `loop_end` en 0 —o
sea un bucle de largo cero—. Hay que marcarle los tres: `loop_begin`, `loop_end` (en
cuadros, calculados del largo real, porque con compresión QOA el arreglo de datos ya
no son muestras) y `loop_mode`. Se hace en código y no en las opciones de importación
a propósito: estos archivos los va a reemplazar alguien con sonidos de banco que
probablemente no traigan metadatos de bucle.

La forma correcta del arranque quedó siendo la tercera: reintentar **solo cuando el
reintento puede producir sonido**. Dentro del alcance, relanzar corresponde; afuera
no produce nada y no corresponde. Las dos versiones anteriores eran las dos formas de
equivocarse.

Y una vez que sonaba, seguía sin escucharse: -12 dB sobre un sample de -18 dB de
energía dejaba el motor que llevás en la espalda a -30 dBFS, con disparos a -1 dB de
por medio. Terminó en -5 dB sobre un sample de -13, medido aislado en -18/-24 dBFS
sostenido. **Los tres problemas dan el mismo síntoma y ninguno se ve leyendo el
código**: los tres se encontraron midiendo.

**El punto flojo de los eventos con nombre está cubierto por un test.** Un golpe es
un StringName que viaja de la coreografía al rig, del rig al personaje y de ahí al
banco; nada obliga a que los tres escriban lo mismo. Un `pump_fordward` en la lista
de impactos no es un error de compilación, es un temblor que no ocurre nunca y que
nadie va a buscar ahí. `check_reload.gd` verifica que todo nombre que el juego
consume exista en alguna coreografía. Por eso mismo la lista de qué golpes son un
impacto vive en `ReloadChoreography.IMPACTS` y no en el personaje: es una propiedad
de los golpes, y ahí la pueden leer la cámara y las pruebas sin arrastrar la red
entera detrás.

**Y el nivel también está cubierto, por el error que lo hizo falta.**
`check_audio.gd` mide cada `.wav` —energía en dB RMS y cuántos milisegundos pasan
por encima de -20 dB del pico— y exige un piso distinto según la clase: un disparo
más que un golpe de recarga, y un golpe más que un roce de tela. Es la prueba que no
existía cuando el banco "funcionaba" y no se escuchaba: todas las demás verificaban
que el sonido **existiera**, que es la pregunta equivocada.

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

## Escenarios

Un escenario es un archivo propio bajo `scenes/levels/`, con `scripts/level.gd`
puesto en la raíz. `main.tscn` trae uno como hijo `Level` y no contiene nada de
geometría: le quedan la UI, los spawners, `Projectiles` y `MatchFlow`. Durante el juego
lo cambia `scripts/escenarios.gd`. Para hacer uno nuevo se duplica `plantilla.tscn` y se
suma a `server.levels`.

Antes todo esto vivía junto en `main.tscn` —geometría, luces, UI y lógica de
sesión en un solo archivo de 559 líneas— y los puntos de aparición eran dos
listas de constantes en `game.gd`. No había dónde poner un segundo mapa, y mover
una plataforma obligaba a editar GDScript para que los puntos la siguieran.

### El contrato

El juego no busca nodos sueltos por la escena: le pregunta al nivel.

| El nivel expone | Lo consume |
|---|---|
| `spawn_points()` | `Game.pick_spawn_point`, al entrar y al reaparecer |
| `pickup_points()` | `Game._tick_pickups`, para sortear dónde sale un jetpack |
| `chest_points()` | `LootWorld`, un cofre fijo por punto |
| `prize_points()` | `LootWorld`, un arma fuerte con granadas por punto |
| `machine_points()` | `LootWorld`, una máquina de inyecciones fija por punto |
| `barrel_points()` | `TachoWorld`, un tacho explosivo por punto |
| `ladders()`, `capsules()` | `Player._collect_level` |

Cada uno lee los hijos de un contenedor del nivel: `SpawnPoints`, `PickupPoints`
y `Ladders`, más `Geometry` para los cuerpos estáticos. Faltar un contenedor no
es un error —un mapa sin escaleras no tiene `Ladders`— salvo los puntos de
aparición, que sin ellos no puede entrar nadie.

**Son contenedores y no grupos porque el orden importa.** Los puntos de aparición
se reparten en orden de llegada alternando entre extremos del mapa, para que dos
jugadores que entran juntos no aparezcan encimados. `get_nodes_in_group` no
garantiza el orden de la escena; los hijos de un nodo sí.

### Las rutas de los bots salen del mapa

`scripts/bots/rutas.gd` arma un grafo: los pisos, y con qué salto, caída o escalera se va
de uno a otro. `scripts/bots/guia.gd` lo sigue tocando solo el input, como una persona.

**Se calcula al cargar el escenario, en el servidor y en otro hilo.** Por eso los saltos se
simulan contra rectángulos con cuentas propias y no con la física del motor. Tarda unos 3 s
en esta máquina; mientras tanto los bots andan como antes. Mover una plataforma en el editor
alcanza para que las rutas cambien.

**Las cuentas repiten las de `Player`.** Si cambia cómo se salta o se camina, hay que
cambiarlas también acá: `check_bots.gd` vuela cada ruta con la física de verdad y avisa si se
separan. Un 3 % que roza un borde se admite, porque el bot que falla un enlace lo encarece.

**De cada cinco ratos, dos los bots van a recorrer** en vez de perseguir. Sin eso todos
terminan en el suelo, que es donde está el rival más cercano.

### De una granada viaja el lanzamiento, no el recorrido

El escenario está quieto, así que con el punto de salida, la velocidad y el tick cada
máquina llega sola al mismo lugar: la cuenta está en `vuelo.gd` y es la misma que dibuja la
trayectoria y la que usan los bots para apuntar.

- **El que la tira la ve en el acto.** La suya arranca antes de la respuesta; el servidor
  valida cantidad, cadencia y de dónde salió, y le pone número o se la rechaza.
- **Cuándo explota y a quién le pega es solo del servidor**, contra el presente y no contra
  el pasado del que tiró: con casi dos segundos de mecha no hay nada que compensar.
- **Los bots prueban un ángulo por tick.** Cada prueba simula el vuelo entero, y las cuatro
  juntas podían comerse un tick en el servidor chico.

### El fuego no sabe de granadas

`fuego_world.gd` tiene dos entradas: `light` prende el escenario y `touch` prende a alguien.
La molotov usa las dos.

- **Del fuego en el mapa viajan los pedazos que arden**, calculados por el servidor, y no el
  punto donde se rompió: el que entra tarde no depende de que su escenario ya esté armado.
- **Que alguien esté prendido viaja en su estado** (`Player.burn_until`), así las llamas se
  le ven en todas las pantallas sin avisos aparte.
- **Dos fuegos encimados no queman el doble.** Se está adentro o no.
- **El lanzallamas viaja como un disparo** (`flame_radius` en el catálogo): cada llamarada es
  una bala que atraviesa gente y se abre (`Bullet._simulate_flame`), así hereda predicción,
  validación y compensación de lag. Lo que se ve es aparte: `chorro.gd` dibuja un chorro
  seguido con la misma velocidad y el mismo ancho.
- **Lo que deja en el piso son pedazos cortos** (`scorch`). Insistir en el mismo lugar los
  renueva en vez de crear otros, y tienen su propio tope: barrer no apaga una molotov.
- **Un tipo nuevo de granada** es una entrada en `granadas/tipos.gd` y un caso en
  `GranadaWorld._explode`. La bolsa entera viaja en un entero, cuatro bits por tipo.

### Los tachos frenan balas y no personas

Un tacho no tiene cuerpo de física. Un personaje que chocara contra algo que puede dejar
de estar daría resultados distintos al rehacer un tick, así que solo existe para las
balas: `Bullet._resolve_hit` le pregunta a `tacho_world.gd` antes de mirar jugadores.

- **Que la bala muera ahí lo resuelve cada máquina; el daño y la explosión, el servidor.**
  Viaja la vida que le queda, y "explotó, y vuelve en tal tick".
- **Un tiro que nace adentro del tacho no le pega.** Si no, parado adelante no se podría
  disparar.
- **La cadena tarda doce ticks por tacho**, para que se vea venir.
- El fondo no puede tener tambores rojos pintados: se confunden con los de verdad.

### Las cápsulas viajan adentro de la simulación

`Player._resolve_capsule` mira solo el input y `capsule_wait`, que es estado de rollback:
el que la usa viaja sin esperar al servidor y los dos llegan al mismo lugar. No hay RPC.

**El dibujo se corta mirando el resultado del bucle, no el tick del viaje**
(`_notice_jump`). Un cliente puede no simular nunca ese tick, y el dueño puede rehacerlo
varias veces; mirando el resultado, el corte, el destello y el sonido salen una vez.
Medido con servidor dedicado, dos clientes y 60-80 ms con jitter: ningún cuadro
intermedio, ni en la pantalla propia ni en la del que mira.

Una cápsula no puede pisar el alcance de un cofre o una máquina: es la misma tecla.
Conviene no apoyarlas en la esquina inferior derecha del mapa, que la tapa el HUD.

### Las piezas

La geometría no se arma con nodos sueltos: cada cuerpo es una instancia de
`scenes/pieces/block.tscn`, un rectángulo macizo con tres propiedades —`size`,
`surface` y `base_color`— de las que sale todo lo demás.

**Es una sola pieza y no cuatro.** El suelo, las paredes y las doce plataformas
son el mismo rectángulo con distinta medida. Lo que los distingue es el material
y el largo, y eso son propiedades, no tipos de nodo. Una plataforma atravesable
va a ser un `bool` más, no una escena aparte.

Antes cada plataforma se editaba dos veces: el `RectangleShape2D` de la colisión
y un `ColorRect` gemelo con los mismos números escritos a mano y con el signo
cambiado. Nada obligaba a que coincidieran, así que una plataforma podía verse
donde no estaba y nadie se enteraba hasta jugar.

**Se estiran con el mouse, y eso costó un plugin.** Un `Node2D` con un `size`
exportado se edita tipeando dos números en el Inspector, y para diseñar un nivel eso
es inutilizable: era lo que hacía que la pieza pareciera un rectángulo horizontal
fijo. Los métodos `_edit_use_rect` y compañía **no se pueden sobrescribir desde
GDScript** —son nativos de `CanvasItem`, el motor llama a los suyos y avisa que el
tuyo no va a correr nunca— así que el camino es un `EditorPlugin` que dibuja las
manijas sobre el viewport y se queda con el arrastre. Está en `addons/piezas`.

La alternativa era hacer del `CollisionShape2D` un hijo de verdad y usar sus manijas
nativas. Se descartó porque devolvería al archivo del nivel una `sub_resource` de
colisión por bloque, que es justo lo que la pieza vino a sacar.

**La textura se repite, no se estira.** Estirar una imagen sobre un bloque de medida
libre deforma el dibujo: la misma pared se vería con ladrillos anchos o finitos según
cuánto mida, y eso delata el truco enseguida. Repitiéndola, la escala del material es
siempre la misma y el bloque puede medir lo que quiera. Y las texturas son **grises**
porque el color se lo pone el material: cuatro imágenes cubren los cuatro materiales
en lugar de dieciséis.

**Los datos derivados no se escriben en el editor.** La capa de física y la metadata
del material salen de `surface` y `blocks_sight`; escribirlas dentro del editor dejaba
la escena marcada como modificada apenas se abría y las terminaba guardando en el
archivo del nivel. Se calculan solo en la partida, que es donde se leen.

**Lo generado no se guarda en el archivo.** La colisión se crea por código y se
agrega *sin owner*, que es como se le dice a Godot que no la serialice; el dibujo
va por `_draw()` y no por un `ColorRect`, igual que la escalera. Un bloque en el
archivo del nivel son tres líneas:

```
[node name="Platform1" parent="Geometry" instance=ExtResource("3_block")]
position = Vector2(320, 1000)
size = Vector2(240, 24)
surface = "metal"
```

Eran catorce, repartidas en tres nodos. La diferencia no es de gusto: un mapa que
entra en una pantalla se revisa en un diff, y uno que no, no.

**El material se elige de una lista, y se ve al elegirlo.** La propiedad `surface`
escribe la metadata `surface`, que sigue siendo lo único que lee el juego; existe
para que en el Inspector sea un desplegable en vez de un campo de texto donde una
errata es un material inexistente que nadie nota. Y el teñido pasó de `Surface.paint`
—que recorría el nivel al arrancar la partida— a `Surface.tinted`, que cada bloque
aplica en su `_draw`: el mapa se ve en el editor con los colores con los que se va a
jugar, que es la única forma honesta de elegir una paleta.

### El arte se genera, y no toca el juego

La refinería sale de dos scripts: `tools/arte/render_refineria.py` la modela y la
renderiza en Blender (color, relieve y emisión) y `tools/arte/pixelar.py` la baja a
pixel art. El primero **lee las plataformas de `arena_01.tscn`**, así que las columnas
y los tensores sostienen al mapa real. La contrapartida: si se mueve una plataforma
hay que volver a generar la capa `media`, o su soporte queda donde estaba.

En el juego lo arma `scripts/arte/refineria.gd`, y cada bloque se viste solo con
`block_skin.gd`. Reglas que conviene no romper:

- **Los faroles se ponen donde están las luces de `Lights`**, no al revés. `Vision` lee
  posición, alcance y energía de esas luces; el color y `height` son libres.
- **El haz visible (`aire.gdshader`) lo iluminan esas mismas luces**, con sus sombras,
  para que lo que se ve oscuro sea lo que esconde.
- **Todo lo grande va partido en tramos.** Godot aplica unas quince luces por objeto
  dibujado y el mapa tiene diecinueve.
- **Sin pantalla no se carga nada**: las imágenes se piden con `load` a través de
  `kit.gd`, que consulta `Presentation`.
- **Cada mapa tiene sus imágenes**, elegidas con `variant` en `Arte` (`_v2` es la Refinería
  actual). Los rectángulos de `Interiores` dicen qué está techado: ahí `Arte` dibuja las
  paredes y las máquinas, y no llueve. No llevan lámparas porque son escondites; los
  testigos de los tableros son dibujo y no revelan a nadie.
- **Lo rojo explota.** Ningún tambor ni contenedor de adorno va en rojo. El color de un
  contenedor es `paint` en el bloque, y no cambia cómo suena.
- **El ruido de los shaders usa un hash entero.** Con el clásico de seno aparecían
  escalones rectangulares, por pérdida de precisión entre celdas vecinas.

### El personaje se dibuja como una sola figura

`tools/arte/personaje.py` modela las partes y las armas; `scripts/arte/figura.gd` las
dibuja donde el rig dejó cada hueso. **El rig no cambió**: los nodos `BodyPart` siguen
siendo la geometría y la pose, y de ellos salen los hitboxes y las comprobaciones.

- **El grano grueso se aplica al final**, sobre la figura armada e iluminada
  (`figura.gdshader`). Pixelar cada parte por separado daría una grilla girada por
  miembro. Por eso las partes se guardan a 1 px, sin endurecer.
- **La capa `_t` es la que toma el color del jugador**; el resto conserva el suyo.
- **La boca del caño cae en `sprite_size.x`**, que es de donde sale el fogonazo. Un arma
  nueva sin dibujo se ve como rectángulo hasta que se agregue a `WEAPON_REACH`.
- **Toda luz nueva necesita `height`.** Sin altura no ilumina lo que tiene relieve.

### Reconocer a cada jugador

Los colores salen de una lista fija de doce (`Player.COLORS`). El servidor reparte el
primero libre al crear el personaje y viaja en ese aviso, así que no se repiten entre
los que están jugando, hasta doce. El contorno lleva ese color y `figura.gdshader`
levanta las sombras (`realce`). El aura es casi blanca: más cargada teñía el metal gris
y se perdían las formas.

### Efectos

Los shaders están en `resources/arte/efectos/`, en la misma grilla de 2 px.
`scripts/efectos/chispas.gd` hace todo lo que salta y tiene un tope de emisores vivos.

- **La onda de la explosión se detiene en el radio que hace daño.**
- **El fuego del jetpack y su luz se apagan con el personaje.** Una luz no hereda el
  desvanecido: sin pasárselo a mano, delata a un rival escondido.

### Los carteles

La tipografía la genera `tools/arte/fuente.py`. Usarla en tamaños múltiplos de 10: en
otros, los píxeles salen desparejos. El HEADSHOT se dibuja sobre la víctima y a la
escala de la cámara; por eso su RPC lleva la posición.

### El techo

`arena_01` está cerrada arriba con el bloque `Ceiling`. La cámara no sube de y=0, y sin
él el jetpack sacaba al jugador de la pantalla. Un nivel nuevo necesita el suyo.

### La sombra, y por qué el oclusor no va donde uno cree

Cada bloque genera también su `LightOccluder2D`, así que las luces del nivel
—todas con `shadow_enabled`— proyectan la silueta de la geometría. Es lo que
convierte la penumbra en escondites: antes el `CanvasModulate` era un filtro de
color parejo y no había un solo lugar del mapa donde no te vieran.

**El oclusor no se apoya encima del bloque sino sobre su base**, y eso no es un
detalle de gusto. Las sombras 2D de Godot no saben de caras: un oclusor que cubre
el dibujo mete al dibujo entero adentro de su propia sombra. Puesto de la manera
obvia, medido sobre capturas del juego:

| | contraste plataforma / fondo | luma metal | luma concreto |
|---|---|---|---|
| Sin sombras | 17,8x | 182 | 123 |
| Oclusor encima del bloque | 4,0x | 41 | 35 |
| Oclusor apoyado en la base | 15,4x | 158 | 123 |

La fila del medio es el escenario entero convertido en siluetas: las plataformas
casi no se despegaban del fondo y los dos materiales dejaban de distinguirse, o
sea que la pieza perdía justo lo que existe para mostrar.

La regla que lo arregla es una sola línea y se lee sola: **un bloque chato es un
piso y uno parado es una pared, y no se iluminan igual.** Al piso la luz le llega
por arriba, así que el oclusor baja hasta apoyarse en su base: la superficie queda
iluminada y la sombra arranca exactamente en el canto de abajo, que es donde
arrancaría de verdad. A la pared la luz le llega de costado y las dos caras
verticales están expuestas, así que correrla sería elegir una: proyecta su
silueta entera. La **forma** del oclusor sigue siendo la de la colisión —una
sombra que no es la pieza es un escondite que no existe— y lo único que cambia es
dónde se apoya. `check_pieces.gd` comprueba las dos cosas.

Nada de esto viaja por la red. Cada máquina calcula sus sombras para su propia
pantalla; que uno vea un rincón y el otro no todavía no cambia lo que el servidor
sabe. Eso es fog of war y va aparte.

### Plataformas atravesables

`one_way` es una casilla del bloque. Lo resuelve el servidor de física con la
normal de la forma, a partir de la posición y la velocidad del tick que se está
simulando: es la misma cuenta en las dos puntas y **no agrega estado de
rollback**, que es lo que la hace segura de encender.

**Bajarse a propósito sí lo agregaría.** Haría falta recordar por cuántos ticks
este jugador ignora esta plataforma, y ese contador tendría que ser estado de
rollback o cliente y servidor no coincidirían sobre si el cuerpo la atravesó.
Mientras eso no exista se desciende por el borde o por una escalera, que es una
regla completa y jugable, no una a medias.

Ninguna plataforma del mapa actual la tiene encendida: cambiar por dónde se pasa
es una decisión de diseño, no un efecto lateral de un refactor.

### La regla de diseño se ve mientras se diseña

`Level._get_configuration_warnings` avisa en el editor cuando un punto de objeto
queda tan cerca de uno de aparición que reaparecer ahí equivale a levantarlo. El
número no es de gusto: son los medios anchos sumados de las dos cajas que se
tocarían, 38 x 48 px.

Esto ya estaba comprobado, pero en `check_jetpack.gd` y **por igualdad exacta**:
dos puntos separados por un píxel pasaban la prueba y se comían el objeto igual.
Un error de diseño de mapa se corrige mirando el mapa, así que el aviso vale más
al lado del nodo que en una consola media hora después. Godot no recalcula esas
advertencias cuando se arrastra un hijo, así que el nivel se las pide él mismo
comparando una huella de los puntos, solo en el editor.

### La rotación

El servidor pasa al siguiente de `server.levels` al terminar cada partida, también si se
fueron todos con la partida empezada. El control de versión ya garantiza que las dos
puntas tienen los mismos archivos, así que por red viaja solo el nombre.

- **Se cambia al volver a la sala, no al arrancar.** El calentamiento sirve para conocer
  el mapa, y el corte cae cuando no hay nada en juego. Va después de limpiar el mundo y
  antes de mudar a la gente, que tiene que aparecer en los puntos del nuevo.
- **Durante la partida se va cargando el que viene**, de fondo (`_warm`).
- **Al que entra se le dice el escenario antes que nada.** Igual puede haber recibido a
  los demás personajes primero, porque el spawner no espera al saludo: por eso
  `Game.on_level_changed` hace que cada uno vuelva a leer sus escaleras.
- **Todo lo que recuerde algo del nivel tiene que enterarse ahí.** Hoy son los cofres y
  las máquinas, las luces de `Vision`, las escaleras y los límites de la cámara. Lo que
  se agregue y lo olvide va a fallar recién en la segunda partida.

Lo comprueba `check_escenarios.gd`.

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
> hacía barrer medio mapa. Por eso al morir se la descuelga (`Player.hold_view`):
> se queda quieta donde moriste, con o sin modo gore, y corta al revivir. Mientras
> tanto el fog también mira desde ahí (`Player.view_position`).

### Qué ve cada uno

La cuenta regresiva **solo la ve el que está esperando**. No hace falta filtrar
nada por red: se lee del personaje propio y de nadie más, igual que la mira y el
HUD del arma.

Viaja el **tick** en que vuelve, no los segundos que faltan. El reloj de
simulación es común a todas las máquinas, así que cada una saca la misma cuenta
sin que haya que ir actualizándola por red, y el número que se ve es exactamente
el que está usando el servidor para decidir.

Al volver se llena la pistola; el resto conserva las balas que tenía. Lo hace cada máquina al ver la
transición de `dead`, sin un mensaje aparte.

---

## Botín: cofres, inventario y armas robadas

Está en `scripts/botin/`. `LootWorld` (nodo `Loot` de `main.tscn`) maneja todo; el
resto dibuja. Lo comprueba `check_loot.gd`.

**Qué armas lleva cada uno es `Player.carried`**, seis bits por lugar (`bolso.gd`), en el
estado sincronizado. Guarda el lugar y no solo cuáles son porque el lugar es la tecla. La
pistola no está ahí: se lleva siempre. `equip()` rechaza las que no están, así que un cliente tocado no
se equipa nada. La munición vive en `WeaponState` (`magazines` y `reserves`) y la
calcula cada máquina.

**Las entregas viajan como suma y no como total.** El servidor va un viaje atrasado:
su total no incluye lo que el dueño acaba de disparar, y pisarlo le devolvería balas.
Una suma se puede aplicar en cualquier momento. `_sync_weapon` corrige cargador y
reserva juntos, porque corregir uno solo inventa balas.

**El avance de abrir no viaja.** `interact` es un input más, replicado a todos, y cada
máquina cuenta los ticks. El círculo se llena sin esperar al servidor, que es el
único que abre y sortea.

**Levantar un arma es un pedido (`_request_pick`) y no el input replicado.** De un toque
corto el servidor puede no ver ningún tick, y el pedido dice además cuál arma vio el
jugador. El servidor la valida con margen, porque cuando le llega el otro ya siguió de
largo. Si hay un cofre al lado, un toque levanta y mantener abre.

**Un arma del piso lleva sus balas** (`magazine`, `reserve`). Si no, soltarla y levantarla
sería recargar gratis.

**Robar tiene dos tiempos.** El que agarra recibe el arma en el momento; el dueño la
pierde al revivir (`stolen_weapon`), y se le avisa mientras espera. Si nadie la
agarró, `retire_drop` la saca del piso en ese mismo tick.

**Un golpe es un proyectil que no vuela.** Pasa por `NetworkWeapon2D` como un disparo
y así hereda predicción, validación y compensación de lag. En su primer tick el
servidor resuelve un arco contra los hitboxes rebobinados, sin atravesar paredes.
Queda un segundo más, invisible, porque netfox lo busca al reconciliar.

**El tipo de granada de un cofre va por turnos y no por sorteo.** Entran tres en total, así
que solo cuentan los dos primeros cofres: sorteando, uno de cada cuatro jugadores no veía
nunca una molotov. Ver `give_chest_grenades`.

### Curaciones

Inyección (`Q`, L3) y botiquín (`F`, R3), en `scripts/botin/curas.gd`. Tiempos y vida en
F1. Lo comprueba `check_curas.gd`.

**Curarse es estado de rollback (`heal_kind`, `heal_ticks`), y abrir un cofre no.** La
diferencia es que curándose se camina lento y no se salta: si cliente y servidor no
coincidieran en el tick en que empezó, calcularían trayectorias distintas. La vida y las
cantidades no son de rollback, así que solo se miran al empezar; cobrar la cura es del
servidor y va afuera (`_settle_heal`).

**La cuenta se queda en el total hasta soltar la tecla.** Así dejarla apretada no gasta la
siguiente. Un bot también tiene que soltarla un tick.

**La barra de la máquina no viaja**: el servidor avisa una vez entre qué ticks se recarga
y cada pantalla la dibuja. Los botiquines salen en `pickup_points()`, los mismos lugares
que el jetpack, y `Game.free_pickup_points()` evita que caigan encimados.

---

## Modo gore

Sangre, cuerpos y miembros. Está en `scripts/gore/` y se prende o apaga desde F1; queda
guardado en `user://gore.cfg`. **Es una preferencia de quien mira y no de la partida**:
apagado, se ve el estallido de siempre, y el de al lado puede tenerlo prendido.

El servidor avisa dos cosas y el resto lo arma cada máquina:

- `play_wound`: a quién, dónde y hacia dónde. No es confiable: perder uno es una
  salpicadura menos.
- `play_death`: lo mismo más **de qué murió** (`muerte.gd`): bala, escopeta, tiro en la
  cabeza o explosión. La explosión gana sobre la cabeza.

El punto del golpe viaja medido desde el cuerpo y no desde el mapa: el impacto se
resuelve contra el pasado, y en la pantalla del que mira esa persona ya está en otro lado.

- **El cadáver copia la pose del instante de la muerte** (`Figura.snapshot`) y cae. Una
  muerte se diferencia de otra por qué uniones se le cortan.
- **La física es de puntos y distancias (`trapo.gd`), no de cuerpos rígidos.** Se probó
  con `RigidBody2D` y `PinJoint2D`: con piezas de 5 px los topes de las articulaciones
  meten energía y el cuerpo salía volando solo.
- **La sangre del cuerpo se pinta sobre la silueta de cada parte** (`manchado.gd`), así
  gira con el brazo y se va con él.
- **Todo está anotado por víctima** y se borra cuando esa víctima vuelve a la vida. No hay
  reloj.
- A un rival que no se ve no se le ve la sangre: lo delataría detrás de una pared.
- Un cadáver cuesta unos 0,2 ms por paso hasta que se queda quieto, y un servidor
  dedicado no arma ninguno.

---

## Ciclo de vida de una partida

Antes de esto no había partidas: había un mundo. El servidor levantaba el cupo
de bots al arrancar y los dejaba jugando **para siempre**. Conectarse dos
semanas después era entrar a una partida en curso con marcadores de miles de
bajas, sin principio ni final, y la instancia —que es *burstable* y cobra por
CPU— quemaba 60 ticks por segundo simulando a nadie.

El modelo ahora es el de cualquier shooter con emparejamiento: se pide partida,
se junta gente en una sala, si no llega nadie más se rellena con bots, se juega
**desde cero**, y al terminar hay un marcador final. Vive en
`scripts/match_flow.gd`.

```
IDLE ──entra alguien──▶ LOBBY ──todos listos, llena──▶ COUNTDOWN ──▶ LIVE
 ▲                        ▲      o vence la espera                    │
 │                        │                                           │
 └── se fue el último     └──── revancha ──── RESULTS ◀── bajas o tiempo
```

| Fase | Qué pasa | Plazo |
|---|---|---|
| `IDLE` | Cero bots, cero jetpacks, cero balas. El servidor solo escucha. | sin plazo |
| `LOBBY` | Se juega en calentamiento: se dispara, no se hiere. Todavía sin bots. | `lobby_wait_seconds` |
| `COUNTDOWN` | Cuenta regresiva a la vista. | `countdown_seconds` |
| `LIVE` | Partida de verdad, marcador desde cero. | `time_limit_seconds` |
| `RESULTS` | Marcador final a la vista, y después todos a la sala. | `results_seconds` |

Los números están en la sección `match` de `config/game_config.json` y se cambian
sin recompilar, por la misma razón que el balance de las armas: el ritmo de una
partida se ajusta jugando.

### El plazo viaja como un tick, no como un contador

El servidor anuncia **una sola vez** "esta fase termina en el tick 45.120", y
cada máquina deriva su reloj de `NetworkTime.tick`, que ya está sincronizado.
Mandar los segundos restantes cada tick sería tráfico constante para un número
que todos pueden calcular solos, y encima parpadearía distinto en cada pantalla.

Como los avisos de fase son eventos puntuales, el que entra tarde se los perdió:
`push_to_peer()` le pone la fase al día en el handshake, al lado de `Tuning`.

### Se resetea el estado, no se recrean los jugadores

Es la decisión de diseño que más cuesta y la que menos se ve.

Lo natural para "empezar de cero" es destruir todos los personajes y volver a
crearlos. **No se puede.** Crear y liberar un `Player` en caliente es el caso que
ya cerraba clientes de golpe: `RollbackSynchronizer` conecta sus señales de forma
diferida (`_connect_signals.call_deferred()` después de `await
NetworkTime.after_sync`) y las desconecta sin condición en `_exit_tree()`, así
que un nodo que entra y sale del árbol antes de que corra el diferido intenta
desconectar lo que nunca conectó. Está medido en el comentario de
`_submit_version`: 2 de cada 4 conexiones caían así con **un solo** bot. Hacerlo
con la partida entera a la vez es ese bug multiplicado por el cupo.

Entonces: los bots sí se destruyen (son del servidor y nadie los está mirando en
ese instante), y a las personas se les resetea el estado **en su lugar**, con
`Player.reset_for_match()`.

Eso obliga a respetar el reparto de estado de siempre. `kills`, `health`, `dead`,
`respawn_tick` y `weapon_index` van por `StateSynchronizer` y se pueden escribir
desde afuera del tick. La posición y el jetpack **no**: son estado de rollback y
quedarían revertidos por la próxima corrección. Se agendan por el mismo camino
que la muerte —`_respawn_to`, que `_rollback_tick` aplica— y esa rama ya se lleva
puesto el jetpack, que es justo lo que hace falta.

### Los historiales por tick tampoco sobreviven

`_history_positions`, `_history_aims` y `_sim_positions` guardan dónde estuvo y
hacia dónde apuntaba cada personaje en los últimos 128 ticks, y son lo que usa el
servidor para resolver un disparo contra el pasado. Si no se vacían al arrancar,
**el primer tiro de la partida nueva se puede resolver contra una posición de la
anterior**: el jugador ya está en su punto de aparición y el servidor todavía
cree que estaba del otro lado del mapa.

Se limpian en `Player.on_match_started()`, que corre en **todas** las máquinas
—disparado por el cambio de fase, no por un RPC propio— porque el cliente
mantiene los mismos anillos para el origen y la dirección de sus propias balas.

### Lo que no se puede hacer: reiniciar `NetworkTime`

El camino obvio para "empezar de cero" es parar y arrancar el reloj de red entre
partidas. **`NetworkTime.start()` hace `_tick = 0`**, y el repo tiene nueve
estructuras indexadas o comparadas contra ese contador: los tres anillos de
historial de cada jugador, `respawn_tick`, `fired_ticks` / `reload_ends` /
`last_event_tick` del arma, `compensation_tick` de la bala, `_last_sync_tick`,
`_trigger_tick`, `_next_retarget` y `_reverse_until` del bot, `_stall_tick` y
`_health_tick`.

Con el reloj de vuelta en 0 y esos valores en el orden de 10⁶, `position_at_tick()`
no encuentra el casillero y **devuelve la posición actual**: la compensación de
lag se apaga en silencio. Y `tick >= respawn_tick` es falso durante horas, o sea
muertos permanentes.

Por eso el reloj de red es monótono para toda la vida del proceso y el ciclo de
partida es un estado propio **por encima** del tick. Anotado acá para que nadie
lo reintente.

### Soltar el peer no es desconectarse

Con una partida que dura para siempre, volver al menú era un camino que casi no
se recorría. Con un ciclo que termina y devuelve a todos al menú, se recorre en
cada vuelta — y estaba roto.

netfox llama a `NetworkTime.stop()` desde `on_client_stop`, y esa señal la dispara
la **caída del servidor**, no el `multiplayer_peer = null` que hace el juego al
volver al menú o al saltar a otra partida. Sin pararlo a mano, el reloj queda
activo y el `NetworkTime.start()` de la conexión siguiente contesta
`ERR_ALREADY_IN_USE` y **no vuelve a sincronizar**: el cliente sigue corriendo el
tick del servidor anterior contra un servidor que va por otro número. Todo lo
indexado por tick pasa a leer el casillero equivocado.

`_teardown_session()` centraliza eso: libera jugadores, proyectiles **y pickups**
—que antes se quedaban, y como el despawn los busca por nombre, un jetpack ya
levantado quedaba dibujado en el piso para siempre— y para el reloj.

### El que llega tarde entra igual

Con un solo puerto y una sola partida por proceso, no dejar entrar a mitad de
partida significa que un amigo que llega treinta segundos tarde espera diez
minutos. Entra ocupando el lugar de un bot y con el marcador en cero, que es lo
que hace Call of Duty. `join_cutoff_seconds` puede cerrar la entrada cerca del final;
está en 0 desde que al terminar se vuelve a la sala, porque el que llega sobre la hora
ya queda adentro para la siguiente.

### Al terminar se vuelve a la sala, no al menú

Antes el servidor cortaba a todos, y eso garantizaba que nadie colgado ocupara un lugar.
Ahora la gente sigue conectada y se la resetea en su lugar, igual que al arrancar. Volver
de `RESULTS` a `LOBBY` hace la misma limpieza local que entrar en `LIVE`, porque el
servidor también mudó y revivió a todos.

De los colgados se ocupa `sala.gd`: pasado `afk_seconds` sin una tecla, afuera. **La mira
no cuenta como actividad**, porque apunta al puntero desde el personaje y gira sola cuando
reaparece en otro lado.

### Los RPC de la sala van en su propio nodo

Godot compara los métodos de red nodo por nodo, y si no coinciden bloquea los de ese nodo.
El aviso de "tu cliente está viejo" vive en `Main`: cada RPC que se agrega o se saca de ahí
hace que los clientes de la versión anterior vean el mensaje genérico en vez de ese.

El nombre y el color son un pedido. El servidor limpia el nombre, lo hace único y reparte
el color si está libre.

### Se corta el daño, no el gatillo

En la sala de espera y en la pantalla de resultados se dispara pero no se hiere.
El fogonazo, el retroceso y el sonido son la mitad de lo que hay para hacer
mientras se espera, y un arma que no responde se siente rota. Lo único que no
puede pasar es que el marcador se mueva antes de que la partida empiece.

### El vigilante de ritmo se suspende fuera de la partida

`_watch_tickrate()` compara ticks contra reloj de pared para decidir si la
máquina da abasto, y baja el cupo de bots cuando no. En una sala de espera el
servidor hace muchísimo menos trabajo, así que la ventana mediría otra cosa — y
peor, la transición de fase le mete un pico que lee como sobrecarga: bajaría el
cupo a cero justo antes de arrancar, y tarda diez segundos en recuperar cada bot.
Es el mismo falso positivo que ya obligó a inventar `HEALTH_WARMUP_MSEC`, y por
eso `begin_match()` además resetea `_health_msec` para que el calentamiento
vuelva a correr.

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

## Fog of war

Dos cosas esconden a un rival: que haya una pared en el medio y que esté **lejos**
y a oscuras. La pared corta de golpe y a cualquier distancia; la oscuridad va
borrando y solo de `NEAR_FADE` para allá. Ninguna de las dos se le aplica nunca al
personaje propio. Lo decide `vision.gd` en cada cuadro.

La pared son tres rayos desde la cabeza del personaje propio a la cabeza, el
centro y los pies del otro; si alguno llega, hay contacto visual.

Es la misma consulta que hace el sonido —`Surface.blocks`, una sola vez y en un
solo lugar— repartida distinto. **El oído reparte los rayos a los costados de la
línea porque el sonido rodea; la vista los reparte sobre el cuerpo del otro porque
la vista no.** Ver alguna parte de alguien es verlo: una cabeza asomando sobre una
plataforma es contacto visual, y con un solo rayo al centro esa situación —que es
la mitad de los duelos de un plataformero— daría invisible.

### Una plataforma frena cuerpos pero no esconde a nadie

**No todo lo que para una bala esconde a una persona.** Que a un rival no se lo vea
porque hay un entrepiso en el medio se lee como una falla del juego y no como una
posición: esconderse se entiende detrás de una pared, no debajo de un piso. Frenar
cuerpos y tapar la vista dejaron de ser lo mismo.

Lo decide cada pieza con `blocks_sight`, que la agrega a `Surface.SIGHT_LAYER` —la
capa 3, la única que mira la vista. Las balas, los pies y el sonido siguen
preguntándole a `WORLD_LAYER` igual que antes, así que apagarlo no vuelve a la
pieza atravesable ni silenciosa. En `arena_01` lo tienen apagado las doce
plataformas y encendido el suelo y las dos paredes; `check_vision.gd` comprueba las
dos listas, porque la propiedad puede andar perfecto y el mapa seguir escondiendo
gente debajo de cada plataforma.

La diferencia no la puede adivinar el código mirando la medida: una plataforma
gruesa y una pared baja se parecen demasiado. La decide quien diseña el mapa.

### La oscuridad esconde, y de a poco

Se suma la luz que le llega al rival de cada lámpara del nivel —con su alcance, su
energía, y descartando las que tienen geometría en el medio— y esa suma pasa por
dos umbrales: `LIT` se ve entero, `DARK` desaparece, y entre medio se desvanece.

**Las zonas oscuras no se dibujan a mano: son las que dejan las lámparas.**
Definir polígonos de sombra aparte habría sido más fácil de ajustar y habría
mentido, porque el jugador elige dónde esconderse mirando la pantalla: el escondite
tiene que ser exactamente lo que se ve oscuro. La contrapartida es que **mover una
lámpara mueve un escondite**, y por eso `Level.lights()` existe y el juego se las
pregunta al nivel en vez de ir a buscar nodos sueltos. La iluminación pasó de
decorado a diseño de nivel.

Que descarte las lámparas tapadas es lo que conecta esto con la Fase 2: la banda de
sombra debajo de una plataforma es un escondite de verdad y no solo una zona más
oscura del dibujo. Y el aura de los personajes no cuenta —no cuelga de `Lights`—
porque el resplandor propio no puede delatar a quien se escondió.

Con las lámparas de `arena_01`, esto deja iluminada cada plataforma y la vertical
de cada farol del piso, y deja dos corredores oscuros de unos 220 px en el suelo,
entre farol y farol. Medido en `check_vision.gd`: alfa 1,00 bajo el farol, 0,70 a
mitad de camino, 0,00 en el corredor.

**El desvanecido es una fracción y no un sí o no.** Un corte seco en un umbral se
ve como un error de dibujo, y además le regalaría al que mira una línea exacta en
el piso a partir de la cual el otro desaparece.

### Pero cerca no se pierde a nadie

La oscuridad esconde a distancia y no al que tenés al lado. Un rival a dos cuerpos
tuyo desapareciendo porque le falta un farol no se lee como sigilo: se lee como que
el juego se rompió, porque lo tenés ahí y lo estás escuchando. Dentro de
`NEAR_FULL` se ve siempre, de `NEAR_FADE` para allá decide la luz, y entre los dos
se cruza de un régimen al otro sin escalón — se toma el máximo entre lo que muestra
la cercanía y lo que muestra la luz.

Salió de jugarlo: la primera versión solo miraba la luz y escondía gente a
quemarropa. **La pared no tiene esta excepción**, y es a propósito: no ver a través
de algo no es un problema de vista cansada, y acercarse no lo arregla.

Los números están puestos contra lo que entra en pantalla, así que el escondite
opera en el último tramo de la vista (entre 520 y 820 px, con unos 800 visibles a cada
lado) y se desactiva más cerca. Empezó entre 220 y 600: jugándolo, los rivales aparecían
demasiado encima.

### Es de cliente, y esa fue la decisión

Cada máquina sigue recibiendo y simulando a todos igual que antes. Ni un byte de
red, ni un tick de rollback, ni una corrección distinta. Lo único que cambia es qué
se dibuja.

La alternativa parece mejor de lejos. Un fog **autoritativo** —el servidor no manda
lo que no podés ver— es lo que hace imposible un wallhack, y netfox lo soporta:
`PeerVisibilityFilter` ya existe y ya lo consumen el `RollbackSynchronizer` y el
`StateSynchronizer`, filtrando estado **e input**. La plomería está hecha. Lo que
cuesta son tres cosas:

1. **Hay que apagar la difusión de input.** `transmit_input()` corre en la máquina
   que posee el input —el cliente— y usa el filtro *local de esa máquina*, así que
   un cliente modificado se difunde a todos y no censura nada. O sea que
   `--sin-input-broadcast` pasa a ser obligatorio.
2. **Y entonces hay que mostrar a los rivales con retraso**, interpolados desde
   estado confirmado, porque sin su input no se los puede extrapolar. Es la pareja
   que ya está descrita en *Palancas de red*.
3. **La prueba de visibilidad hay que compensarla por lag**, igual que los
   disparos: si se pregunta "¿A ve a B?" en el tick de ahora en vez del que A está
   viendo, se le oculta a alguien que A tiene en pantalla y su tiro no registra.

Se eligió no pagar nada de eso: hoy la trampa no es el problema y la fluidez sí.

**Y el ítem de visión de rayos X decide el empate.** Del lado del cliente es dejar
de ocultar y se ve en el mismo cuadro. Con culling autoritativo el servidor tendría
que empezar a mandarte gente al agarrarlo, así que el efecto llegaría una latencia
tarde y con todos apareciendo de golpe — el ítem se sentiría roto justo en el
instante en que tiene que sentirse poderoso. El enganche es `Vision.reveal(segundos)`.

Consecuencia útil: **el fog y la palanca de ancho de banda quedaron
desacoplados.** Cuando el mapa crezca y haga falta `--sin-input-broadcast` para
escalar, esa es una decisión aparte que no toca nada de esto.

### Los bordes del mapa los declara el mapa

Los límites de la cámara eran cuatro números fijos con la medida de la arena,
escritos en `player.tscn`. Es la misma clase de error que los puntos de aparición
en `game.gd`, con la misma consecuencia: agrandar el mapa dejaba a la cámara
frenando contra una pared que ya no existía —se siente como un bug del motor— y el
segundo mapa era imposible. Ahora salen de `Level.size`, que el personaje consulta
al aparecer.

### El aura se apaga primero

Cada personaje lleva un `PointLight2D` con su color. Es una luz: atraviesa paredes
por su cuenta, así que ocultar el cuerpo y dejar el aura no oculta nada. Se apagan
juntos.

**Las balas y el fogonazo no se ocultan, y es a propósito.** Un disparo detrás de
una pared deja ver el trazador y el destello aunque no veas al tirador: disparar
te expone. Es lo que premia el sigilo sin necesidad de una mecánica más, y es la
contraparte visual de que el sonido ya llega tapado pero llega.

### Una sola función decide si un personaje se dibuja

Muerte y fog son dos razones distintas para apagar el mismo dibujo, y por eso
`Player._refresh_visibility()` guarda las dos y aplica la conjunción. Con dos
lugares escribiendo `visible`, un rival que muere escondido y reaparece a la vista
se queda invisible para siempre: la muerte lo apagó y el fog nunca lo vuelve a
prender porque nunca cambió de estado. `check_vision.gd` corre exactamente ese caso.

### El fantasma, y por qué la oscuridad no deja ninguno

Al perderlo de vista queda su silueta en la última posición conocida, apagándose en
350 ms. **No es el personaje desvaneciéndose: es una marca de dónde estaba.** Un
rival que se desvanece mientras sigue caminando dice una mentira —esa no es su
posición, es la que tendría si no se hubiera escondido— y el jugador le apunta.

Sale cuando alguien **desaparece de golpe estando bien visible**: de 0,5 para
arriba a 0 en un cuadro. Esa sola regla separa los dos casos sin preguntarle a
nadie cuál fue la causa. Meterse detrás de una pared corta de 1 a 0 y deja la
marca; alejarse de una lámpara pasa por todos los valores intermedios y se apaga
sin dejar nada. Que sean distintos es correcto: de la pared sabés dónde entró, de
la oscuridad no, y una marca sería regalar una posición que nadie vio.

Además resuelve el problema práctico más grande de este sistema, que es el
parpadeo: alguien que se asoma y se esconde en una esquina prendería y apagaría a
60 Hz. Dura poco a propósito: es el margen para girar la cabeza, no una pista que
alcance para apuntarle.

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

## `is_fresh` no sirve para gatear lo que se agenda desde afuera

Callejón sin salida, recorrido y medido. Está acá para que nadie lo reintente.

`_rollback_tick(delta, tick, is_fresh)` recibe un tercer parámetro que el juego
ignora. Todo lo que el servidor decide fuera de la simulación —el teletransporte
del respawn (`_respawn_to`), el jetpack levantado (`_pickup_pending`)— se agenda
en una bandera y se consume adentro del tick, que es lo correcto: son estado de
rollback y escribirlos desde afuera queda revertido.

**La observación que parece pedir la guarda es cierta.** El bucle recorre
`range(from, to)` donde `from` es el tick más viejo que hay que rehacer, así que
el primer tick que procesa está en el pasado: unos diez con la redundancia
puesta, y hasta sesenta con jitter. La bandera se consume ahí, o sea que el
servidor graba y transmite estado de ticks que ya había confirmado.

**Y la guarda igual está mal, porque rompe el jetpack.** El tick fresco es el
**último** del bucle. Al cuadro siguiente el rollback vuelve a arrancar desde un
tick anterior, restaura `has_jetpack = false` del historial y re-simula hacia
adelante — y como la bandera ya se consumió, no se vuelve a aplicar nunca. El
jetpack se levanta y desaparece en el mismo suspiro.

Medido con servidor dedicado y un cliente real:

```
[dbg] give_jetpack 414865725 tick=3451
[dbg] pend 414865725 tick=3451 fresh=true now=3452
[netcheck] tick=3480 ... 414865725=(252.6, 1115.9) hp=60 ... arma=pistola     <- sin jp=
```

El código actual funciona por el motivo opuesto al que sugiere la guarda:
aplicar en el tick **más viejo** hace que el valor se propague por todo el bucle
y quede grabado en cada tick posterior.

### Cómo se vería bien

No es una guarda, es un cambio de representación: en vez de una bandera de una
sola vez, guardar **el tick del evento** y aplicarlo siempre que la
re-simulación pase por él. Eso es idempotente bajo rollback —replayar el mismo
evento en el mismo tick da el mismo resultado— y no reescribe nada anterior al
evento. No está hecho, y no se hace sin medir.

### Por qué las pruebas no lo vieron

`check_jetpack` levantaba un **listen server sin clientes**. Ahí netfox rehace
un solo tick por cuadro: el tick más viejo del bucle y el tick nuevo son el
mismo, así que los dos caminos pasan. La regresión llegó a producción con las
trece comprobaciones en verde.

Ahora la prueba fuerza la condición real con dos llamadas, y hacen falta las dos:

```gdscript
rollback.notify_resimulation_start(desde)   # agranda el rango del bucle
rollback.mutate(_victim, desde)             # y permite re-simular al personaje
```

Sin `mutate`, `_can_simulate` contesta "no" para el personaje propio de un listen
server —no hay input remoto que haga retroceder su tick más viejo— y el bucle
recorre diez ticks sin tocar a nadie: la prueba pasa con el bug puesto.

Y hay un tercer detalle que también costó una corrida: **el forzado tiene que
encenderse antes de levantar el jetpack**. Encendido después, el bucle arranca en
un tick que ya tiene el jetpack grabado, lo restaura, y no rompe nada.

### El interpolador tiene que enterarse de los saltos

`TickInterpolator` interpola la posición entre el tick anterior y el actual en
cada cuadro de dibujo. Un salto de posición dentro de la simulación —el respawn
(más de mil píxeles) o el centrado al agarrarse de una escalera (hasta 48 px)— no
se dibujaba como un corte: se dibujaba como **el cuerpo barriendo el mapa a toda
velocidad, con la cámara colgada de él**.

netfox trae `teleport()` exactamente para eso y no se estaba llamando en ningún
lado. Ahora se llama en las dos discontinuidades y en el arranque de partida.

### El anillo de correcciones no puede quedarse ciego

Las ramas de muerte y de respawn de `_rollback_tick` salían antes de
`_note_resimulation()`, que es lo único que refresca el anillo que detecta
correcciones. Con tres segundos de espera (180 ticks) contra un anillo de 128, el
anillo entero se vencía: las primeras correcciones después de volver no se
detectaban y el salto se mostraba **crudo**, justo en el momento en que el
personaje vuelve a ser visible y el jugador lo está mirando. Ahora las dos ramas
lo llaman antes de salir.

---

## Palancas de red que se miden sin recompilar

La regla del proyecto es medir antes y después. El problema era el costo de cada
medición: recompilar, exportar servidor y cliente, reiniciar el servicio y
**reenviarle el build al otro jugador**, porque el chequeo de versión rechaza
clientes distintos. Con ese costo, no se mide.

Estas tres no tocan el protocolo —no cambian qué se manda ni cómo se
interpreta, solo cuánto y cuándo— así que un cliente con la bandera puesta y otro
sin ella siguen jugando la misma partida. Viven en `scripts/netcode.gd`.

| Bandera | Qué mueve | De fábrica |
|---|---|---|
| `--display-offset N` | Cuántos ticks atrás se dibuja el mundo | 0 |
| `--input-redundancy N` | Copias de ticks pasados por paquete de input | 10 |
| `--sin-input-broadcast` | Apaga la difusión del input a todos los peers | encendida |

### `--display-offset`: el buffer de interpolación que faltaba

Con 0 —el valor de fábrica— los personajes ajenos y los bots **no se dibujan
desde estado confirmado: se extrapolan** hacia adelante con el último input
conocido. Cada vez que un bot cambia de rumbo sin avisar, la posición inventada
la desmiente el estado del servidor. Eso es "el bot aparece en otro lado".

Dibujando 2 o 3 ticks atrás (33-50 ms), el estado del servidor tiene tiempo de
llegar antes de que haga falta, y la mayoría de esas extrapolaciones pasan a ser
interpolación entre estados confirmados.

**El costo hay que mirarlo de frente:** netfox aplica el retraso a *todo*,
incluido el personaje propio, así que son 33-50 ms de latencia visual sobre el
propio input. En un shooter eso se siente. Por eso quedó como medición y no como
valor nuevo por defecto: hay que jugar las dos y decidir cuál molesta menos.

Separar las dos cosas —presente para el propio, retraso para los ajenos, que es
lo que hace la industria— requiere un buffer por entidad y no la palanca global
de netfox. El anillo de 128 ticks que cada `Player` ya mantiene es exactamente el
dato que haría falta.

### `--sin-input-broadcast`: la palanca de ancho de banda más grande

netfox lo dice en su propia documentación: *"Turning this off is recommended to
save bandwidth and reduce cheating risks"*. Viene encendido.

Con la difusión encendida, `transmit_input()` hace un `rpc_id` **por cada peer**.
O sea: cada cliente manda su input una vez por cada otro jugador —relayado por el
servidor, porque en topología cliente-servidor un RPC entre clientes pasa por el
medio— y el servidor manda además el input de cada bot a cada cliente. Con el cupo
en 6 y `input_redundancy` en 10, es el mismo paquete de input multiplicado por
cincuenta.

**Lo que se pierde es real y hay que decirlo:** sin el input ajeno, el cliente no
puede extrapolar a los demás y los muestra desde el último estado confirmado. Va
de la mano de `--display-offset`: apagar la difusión sin dar algo de retraso deja
a los rivales avanzando sin input y corrigiendo de golpe. La pareja que usa la
industria es exactamente esa — entidades remotas interpoladas desde estado
confirmado, con retraso.

### `--input-redundancy`

Está en 10 contra el 3 de fábrica, y CONTEXTO.md ya lo anotaba como puesto "sin
evidencia de que ayude". Multiplica por diez el tamaño de cada paquete de subida.

Lo que **no** hace, aunque lo parezca, es profundizar el rollback en condiciones
normales: `_RedundantHistoryEncoder.apply()` solo marca como nuevo lo que no tenía,
así que con los paquetes llegando bien, únicamente el tick más reciente es nuevo.
Lo que sí decide es cuántos ticks se recuperan de una pérdida.

---

## Qué no está hecho

Lo de acá abajo está ordenado por cuánto explica de los síntomas que todavía se
sienten jugando: personajes que aparecen en otro lado, balas que doblan y tirones.
Los cuatro primeros salieron de una auditoría del código y están localizados con
archivo y línea, pero **ninguno está medido**, que es la diferencia entre un
hallazgo y una mejora.

**`dead` gatea la simulación y no es estado de rollback.** `dead` viaja por
`StateSynchronizer`, que lo aplica con el último valor recibido sin alinearlo con
el tick que se está simulando; pero `_rollback_tick` lo usa para decidir si el
personaje se mueve (`player.gd`, rama `if dead:`). Cada cuadro el cliente
re-simula ~RTT/2 ticks de pasado con el `dead` de **ahora**: cuando llega la
noticia de una muerte, los ticks pasados en los que el personaje estaba vivo y en
movimiento se rehacen congelados. El arreglo no es obvio —moverlo a
`STATE_PROPERTIES` choca con el motivo por el que la vida no va por rollback, que
está explicado en *Reparto de estado*— y probablemente necesite
`NetworkRollback.mutate()`.

**`_crouched` y la caja de colisión no son estado de rollback.** `_resolve_crouch`
tiene histéresis: `if _crouched and not wanted and not _can_stand_up()`. Y
`_can_stand_up()` hace `test_move()` con la caja que dejó el último tick
procesado, no la del tick que se está rehaciendo. El comentario del código admite
el problema y afirma que no afecta a la posición; la auditoría dice que sí, porque
la postura también elige `top_speed` en `_apply_movement`. Se resuelve con una
propiedad pública `crouched` con setter que reaplique la forma, agregada a
`STATE_PROPERTIES`.

**`input.jump` es de flanco y la predicción del servidor lo repite.** Cuando falta
el input de un tick, netfox devuelve el **snapshot completo** del último input
conocido —`jump = true` incluido— y con `enable_prediction` el servidor lo
re-aplica en cada tick predicho hasta que llegue el paquete siguiente. En el
cliente el flanco dura un tick. Si en esa ventana el cuerpo toca piso, el servidor
salta y el cliente no: dos trayectorias verticales distintas para el mismo input.
El arreglo es anular las señales de flanco en los ticks predichos
(`_rollback.is_predicting()`), y vale también para `shoot`.

**La cámara cuelga de `Visuals`, así que se lleva puesto el desfasaje entero.**
`_visuals.position = _visual_error` mueve todo lo que cuelga de `Visuals`, y ahí
adentro está la `Camera2D`. Con el techo de 320 px y una reabsorción de hasta
900 px/s, una ráfaga de correcciones desplaza **el encuadre** y después lo barre
de vuelta: el escenario, los rivales y las balas se deslizan en pantalla sin que
nadie los haya movido. Eso es lo que mide `_diag_world_max`. Se arregla colgando
la cámara del `CharacterBody2D` en vez de de `Visuals`, o dándole una fracción
chica del error.

**Fuga en `NetworkWeapon._projectiles`.** El addon guarda una entrada por cada
disparo **aceptado** y solo borra los rechazados. Cada `Player` tiene su propio
`Weapon`, y en un servidor dedicado los nodos de los bots viven lo que viva el
proceso. Con el ciclo de partida esto ya no crece indefinidamente —los bots se
destruyen al terminar cada partida— pero el diccionario de una persona sigue
creciendo mientras juega. Se barre desde `weapon.gd` purgando las claves cuyo
proyectil ya no es válido.

**Corrección por umbral.** Hoy se corrige siempre, por chica que sea la
diferencia. Los shooters comerciales ignoran errores por debajo de un umbral.
Es la otra mitad de lo que hace que Apex se sienta como se siente.

**Interpolación de entidades remotas con buffer, separada del jugador propio.**
`--display-offset` (ver *Palancas de red*) ya permite dibujar el mundo N ticks
atrás, pero netfox aplica ese retraso a todo, incluido el personaje propio. Lo que
falta es hacerlo **solo** para los ajenos, que es lo que hace la industria. El
anillo de 128 ticks que cada `Player` ya mantiene es el dato que haría falta.

**Reconexión.** Si se corta, el cliente vuelve al menú y hay que reconectar a
mano.

**Emparejamiento de verdad.** El sistema de partidas hermanas por puerto existe
(`_sibling_ports`, `_match_full`, `_hop_to_sibling`) pero en producción
`match_ports` es `[9000]`, o sea que la lista de alternativas sale siempre vacía y
"partida llena" es un callejón sin salida que devuelve al menú. Recién tiene
sentido con una máquina que aguante más de una partida.

**Anti-cheat más allá de lo estructural.** El servidor valida input, cadencia y
distancia, pero no hay detección de patrones.

**Sonidos de verdad.** El audio del juego está terminado y suena, pero con
placeholders en la recarga y los pasos: hay que reemplazar esos `.wav`
de `audio/` por sonidos de banco, como ya se hizo con el resto. No requiere tocar código —
mismo nombre de archivo y listo—, y `check_audio.gd` avisa si los nuevos vienen sin
nivel.

**Lo que todavía no tiene sonido:** el daño recibido, la muerte, el pickup del
jetpack, y la interfaz. Todos tienen ya el evento donde engancharse.

**Reverberación por ambiente.** Hoy la espacialidad es volumen: distancia, altura y
material. Lo que no hay es color — un disparo bajo techo y uno al aire libre suenan
igual. Eso ya necesita buses de audio con efectos, y el material del escenario ya es
el dato del que saldría.

**Buses de audio.** Hoy todo va a Master con un volumen por constante. El día que
haya música o voz, eso pasa a ser una mesa.

**Bombeo con peso.** El bombeo de la escopeta es hoy solo un gesto: nada impide
disparar antes de que termine. Hacerlo bloquear es un nerf real a un arma que ya es
la más situacional del catálogo, y eso se decide jugando.
