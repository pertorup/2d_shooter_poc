# Contexto de trabajo

Estado del proyecto para retomar la conversación en otra sesión. La explicación
técnica del netcode está aparte, en [ARQUITECTURA.md](ARQUITECTURA.md).

**Última versión desplegada: v0.11.0** (30 de diciembre de 2026)

---

## Qué es esto

Shooter plataformero 2D multijugador en Godot 4.7.1 con netfox. Es un banco de
pruebas de netcode antes que un juego: la prioridad hasta ahora fue que la capa
de red esté sólida, no el contenido.

El proyecto es un repositorio git. La rama de trabajo es `main`, que sigue a
`origin/main`. `player_skeleton` (rig por partes) ya está mergeada adentro y no
hace falta seguir usándola; `main_aim` quedó en la base común.

---

## Infraestructura

| | |
|---|---|
| Servidor | Oracle Cloud Free Tier, `163.176.123.113`, UDP 9000 |
| Instancia | VM.Standard.E2.1.Micro, x86_64, Ubuntu 24.04, 2 vCPU / 954 MB |
| Clave SSH | `d:\Bajados\ssh-key-2026-08-01.key` (usuario `ubuntu`) |
| Servicio | systemd `platformer@<puerto>` (hoy `platformer@9000`), `enabled`, sobrevive reinicios |
| Godot | `D:\Godot\Godot_v4.7.1-stable_win64_console.exe` |

Ver logs en vivo:

```bash
ssh -i d:\Bajados\ssh-key-2026-08-01.key ubuntu@163.176.123.113 "journalctl -u platformer@9000 -f"
```

Reiniciar el servicio:

```bash
ssh -i d:\Bajados\ssh-key-2026-08-01.key ubuntu@163.176.123.113 "sudo systemctl restart platformer@9000"
```

### Dos capas de firewall

Oracle filtra en dos lugares independientes y **ambos están ya abiertos** para
UDP 9000. Si alguna vez deja de conectar, revisar en este orden:

1. `sudo iptables -L INPUT -v -n` en la instancia — las imágenes de Oracle traen
   un `REJECT` final que descarta todo lo no permitido explícitamente. Es la que
   más se olvida.
2. Security List de la VCN `vcn-pertorup` en la consola web.

Diagnóstico previo: `sudo ss -ulnp | grep 9000` tiene que mostrar `0.0.0.0:9000`.
Si eso está, el problema es de firewall y no del juego.

ICMP está cerrado, así que **`ping` a la instancia no funciona** — no es señal
de que esté caída.

---

## Deploy

```bash
.\deploy.ps1
```

Exporta servidor Linux y cliente Windows, sube el binario, reinicia el servicio,
**verifica que la versión que reporta el servidor sea la esperada** (aborta si
no), y arma el zip versionado con un `JUGAR.bat` que ya trae la IP.

`-SoloServidor` omite el cliente para iterar rápido.

Antes de correrlo hay que subir `CURRENT` en `scripts/version.gd`. El servidor
rechaza clientes con versión distinta, así que **todo cambio obliga a reenviarle
el zip nuevo al otro jugador**. Es a propósito: una desincronización silenciosa
es imposible de diagnosticar desde adentro de una partida.

El zip queda en `builds\PlatformerTest-cliente-vX.Y.Z.zip` (~38 MB).

**Aviso para quien reciba el ejecutable:** Windows SmartScreen lo bloquea por no
estar firmado. Hay que ir a "Más información" → "Ejecutar de todas formas".

---

## Cómo correrlo

| Modo | Comando |
|---|---|
| Probar en esta máquina, sin exportar | doble click en `PROBAR.bat`; con `3` arranca directo, sin sala de espera |
| Cliente normal | doble click en `JUGAR.bat` |
| Cliente manual | `PlatformerTest.exe -- --client 163.176.123.113` |
| Servidor dedicado | `--headless -- --dedicated --port 9000` |
| Host que además juega | `-- --server` |

### Flags de prueba

| Flag | Qué hace |
|---|---|
| `--bot` | input sintético, persigue al rival y dispara |
| `--erratic` | bot con input **irregular en el tiempo**, tipo humano |
| `--peaceful` | el bot no dispara (sin muertes ni respawns) |
| `--diag` | vuelca correcciones de posición cada 600 ticks |
| `--no-smoothing` | apaga el disimulo de correcciones, para comparar a ojo |
| `--no-lag-comp` | apaga la compensación de lag |
| `--sim` | conecta por el NetworkSimulator de netfox (solo en editor) |
| `--escenario X` | en el servidor: juega siempre en ese, sin rotar |
| `--directo` | con `--server`: empieza a jugar sin sala ni cuenta regresiva |
| `--nombre X` | juega con ese nombre sin guardarlo |
| `--jetpack` | todos arrancan con jetpack, y se les repone al reaparecer |
| `--arsenal` | en el servidor: todos arrancan con todas las armas |
| `--weapon N` | arranca con el arma N (desde 0); en un cliente, el servidor necesita `--arsenal` |
| `--ledge` | maniobra fija: tirarse por el borde e ir y venir contra la plataforma |
| `--display-offset N` | dibuja el mundo N ticks atrás (buffer de interpolación) |
| `--sin-input-broadcast` | el input va solo al servidor, no a todos los peers |
| `--sin-gore` | arranca sin sangre ni cuerpos, sin tocar lo guardado en F1 |
| `--input-redundancy N` | copias de ticks pasados por paquete de input (10 de base) |

**`--ledge` es el peor caso del netcode.** Ahí unos pocos píxeles deciden si el
cuerpo roza la plataforma o pasa de largo, y `move_and_slide` da resultados muy
distintos en cada caso: cliente y servidor divergen con la menor diferencia de
timing. El bot errático mueve mucho pero rara vez cae justo en esa situación.

El `--diag` de un cliente reporta, cada 10 s:

```
[diag] N corr (aire, pared) · media · max | ROLLBACK t | TIRON | OFFSET | MUNDO
```

`ROLLBACK` es lo más útil: cuántos ticks atrás está rehaciendo netfox. En calma
son 3-5; un pico de jitter lo lleva a 20-64, y **esos son los que producen las
correcciones grandes**. `TIRON` es cuánto se movió el dibujo entre dos cuadros,
o sea el tirón que percibe el ojo.

**`--erratic` importa más de lo que parece.** El bot normal deriva su input del
número de tick, o sea que es perfectamente predecible: cuando al servidor no le
llega un input y repite el último, acierta. Eso hace que el banco de pruebas
**no pueda reproducir** los problemas que aparecen con un humano al teclado. Ya
me pasó de medir 0 error con bots normales mientras el juego real tironeaba.

### Simulador de red

Se activa por ajustes del proyecto (`netfox/autoconnect/*`): `enabled`,
`simulated_latency_ms`, `simulated_packet_loss_chance`. Después se lanzan dos
instancias con `-- --sim --bot`.

**Limitación importante:** simula latencia **fija** más pérdida aleatoria. No
simula *jitter*, que es el problema real de la red del usuario. Ya me llevó a
conclusiones equivocadas.

**Dejar siempre estos ajustes en 0 / false al terminar de medir.**

---

## Estado actual

Funciona y está verificado punta a punta:

- Servidor dedicado en Oracle bajo systemd, 60 ticks/s exactos, load 0.00
- Dos clientes exportados conectando por internet, RTT ~50 ms
- Predicción del cliente, reconciliación, compensación de lag
- Chequeo de versión con rechazo explícito
- Marcador de bajas, cámara por jugador, mira
- Controles fijos: WASD para moverse (W salta, S se agacha), mira libre con el
  mouse, clic izquierdo para disparar, R para recargar. El panel F1 ya no ofrece
  reasignarlos ni cambiar de esquema, y los parámetros de apuntado quedaron
  ocultos: la decisión está tomada. Todo el sistema sigue entero por debajo
  (`Controls.SCHEMES`, `--scheme N`) para volver a ofrecerlo cuando haga falta
- Jetpack: aparece cada 10-60 s en el mapa, se levanta pasando por encima, vuela
  con la barra espaciadora (reasignable en F1) y se pierde al morir. Barra de combustible en el HUD. Los bots
  no lo levantan por ahora (se llevarían casi todos y quedaría imposible de
  probar); `--jetpack` se lo da a todos para probar el vuelo sin buscarlo
- Escaleras colgantes a tres plataformas elevadas. Se pasa corriendo por delante
  sin engancharse; W sube, S baja, soltar la tecla frena, A o D suelta, y se
  puede disparar trepando
- Tres lugares de arma: la pistola siempre en el 1, con reserva infinita, y dos libres
  (2 y 3) para cualquier otra, de fuego o de mano. La rueda del mouse pasa de una a otra;
  con joystick, RB y la cruceta. Cuántos lugares libres hay se ajusta en F1
- Las armas del piso se levantan con E, nunca solas. Sin lugar, se cambia por la que está
  en la mano (o por la última usada, con la pistola), que queda en el piso con sus balas
  30 segundos. De una que ya se lleva se toman las balas con pasar por encima. Lo
  comprueba `check_loot.gd`
- Se juega con teclado y mouse o con joystick, y se cambia de uno a otro tocándolo:
  manda el último aparato usado (`Controls.pad_in_use`), que también decide qué
  botón dibujan los avisos. El mapa de botones está en `Controls.PAD_BUTTONS` y en F1.
  Lo comprueba `check_pad.gd`
- Nueve cofres (`ChestPoints` en el nivel) que se abren manteniendo E y dan un arma,
  munición si ya estaba, o la dejan en el piso si no entra. Al morir se conservan armas y balas, sin recargar; la
  que estaba en la mano queda en el piso hasta que el dueño vuelve, y quien la
  agarre se la roba. Tiempos y apagado en F1. Ver "Botín" en ARQUITECTURA.md
- Dos curaciones que se guardan y se aplican manteniendo la tecla, indefenso y a paso
  lento: inyección (Q, 40 de vida, hasta 2) y botiquín (F, vida entera, 1). Las
  inyecciones las dan tres máquinas (`MachinePoints` en el nivel) que se recargan después
  de cada una; el botiquín aparece al azar. Los bots también las usan
- Dos cápsulas de teletransporte en Refinería, una por punta: E lleva a la otra en el
  acto. Hay que soltar la tecla para volver a usarla, y curándose no se puede. El
  destello y el sonido salen en las dos puntas. Los bots no las usan. Lo comprueba
  `check_capsulas.gd`
- Dos plataformas pegadas al techo (`AltaIzq` y `AltaDer`) a las que solo se llega
  con jetpack. Cada una tiene un tacho y, flotando, un arma fuerte con una granada de
  cada tipo (`PrizePoints`, `premio.gd`): se levanta con E y vuelve a los
  60 s. Se turnan lanzacohetes y lanzallamas: una empieza con cada uno, y al volver trae
  el otro. Lo comprueba `check_premios.gd`. Ahí no aparece gente ni objetos
  sueltos, y la prueba lo vigila
- Granadas (`scripts/granadas/`): cada cofre trae dos de un tipo además del arma, un
  cofre comunes y el siguiente molotovs, y se
  llevan tres **entre todos los tipos**. Clic derecho apretado (LB en el joystick) muestra
  la trayectoria y al soltarlo se tira; **V** (cruceta a la derecha) cambia de tipo. La
  tecla para cambiar está en prueba. Los bots las usan, sobre todo contra alguien tapado.
  - La común rebota, explota a los 1,8 s, le pega también al que la tiró y las paredes la
    tapan. Lo comprueba `check_granadas.gd`
  - La molotov se rompe contra lo primero que toca, incluida una persona, y prende el piso
    o la pared seis segundos. Lo comprueba `check_fuego.gd`
- Fuego (`scripts/fuego/`): 25 de vida por segundo adentro y 10 los tres segundos que se
  sigue prendido al salir. Calienta los tachos hasta que explotan. El que muere quemado
  deja un cuerpo que arde hasta que vuelve
- Lanzallamas: sale de los cofres tan seguido como el lanzacohetes, y de las plataformas
  altas. Tanque de 6 s, recarga de 2,5 s y un tanque de repuesto. Llega a 270 px y atraviesa
  a la gente: 70 de vida por segundo más lo que sigue ardiendo. Donde pega deja fuego dos
  segundos, que también quema al que lo tiró (en F1: "Lanzallamas: arde el piso"). Los bots
  lo usan y se acercan para eso. Lo comprueba `check_lanzallamas.gd`
- Trece tachos rojos explosivos (`BarrelPoints` en el nivel). Aguantan 60 de daño (tres
  tiros de pistola), se prenden fuego al lastimarlos y al explotar le pegan a todos,
  también al que tiró. Saltan en cadena y vuelven a los 25 s. No frenan a nadie. Se
  ajustan en F1. Lo comprueba `check_tachos.gd`
- Los bots suben: conocen los saltos y las escaleras de cada mapa, persiguen al rival a
  otro piso y de a ratos salen a recorrer. No usan cápsulas ni las plataformas de jetpack.
  Las rutas se calculan solas del mapa, sin marcar nada. Lo comprueba `check_bots.gd`
- Mapa 4000×1200 con cinco interiores a oscuras y un recorrido alto por el puente grúa
- Personaje armado como rig por partes (`scenes/player_rig.tscn`), preparado
  para sprites y skins. Todavía son rectángulos: no hay arte ni animaciones.

### Ciclo de partida

**Hasta v0.8.3 el servidor no tenía partidas: tenía un mundo.** Levantaba el cupo
de bots al arrancar y los dejaba jugando para siempre. Conectarse después de unos
días era entrar a una partida en curso con marcadores de miles de bajas, y la
instancia quemaba CPU simulando a nadie las 24 horas.

Desde v0.9.0 hay un ciclo de verdad, en `scripts/match_flow.gd`:

```
IDLE ──entra alguien──▶ LOBBY ──todos listos, llena──▶ COUNTDOWN ──▶ LIVE
 ▲                        ▲      o vence la espera                    │
 │                        │                                           │
 └── se fue el último     └──── revancha ──── RESULTS ◀── bajas o tiempo
```

- **Sin nadie conectado no se simula nada**: cero bots, cero jetpacks, cero balas.
- El primero que entra abre una **sala de espera de 45 s** por si llega alguien
  más. En la sala se dispara pero no se hiere. Con **Enter** (Select en el joystick)
  cada uno marca listo, y con todos listos no se espera más.
- Vencida la espera (o llena de gente, o todos listos), **5 s de cuenta regresiva** y arranca la
  partida **desde cero**: marcador en 0, todos vivos, mapa limpio, relleno con
  bots hasta el cupo.
- Termina con **30 bajas o 10 minutos**, lo que llegue primero. Después,
  **12 s de marcador final** y todos de vuelta a la sala, sin desconectarse. Enter en
  el marcador es la revancha: si la piden todos, se pasa de largo.
- **Cada partida va al escenario siguiente** de `server.levels`. Se cambia al volver a la
  sala.
- El que llega a mitad de partida entra ocupando el lugar de un bot.
- **Los bots son relleno mientras no haya gente.** Con `fill_with_bots` en 0 la sala no
  tiene plazo: arranca al llenarse, o cuando todos marcan listo si son dos o más.
- Al que no toca nada durante 3 minutos se lo saca, así nadie dormido deja al servidor
  jugando solo.

Los números están en la sección `match` de `config/game_config.json` y se
cambian **sin recompilar**. El porqué de cada decisión está en ARQUITECTURA.md.

Para probar sin esperar los 25 s, las comprobaciones headless llaman a
`match_flow.start_now()`, y a mano está `--directo` (`PROBAR.bat 3`). El servidor
dedicado la ignora a propósito:
esperar es lo que hace que dos personas caigan en la misma partida.

### Menú y sala

Desde v0.12.0. **JUGAR** conecta a `server.address` de `game_config.json`, así que
`JUGAR.bat` ya no pasa la IP; `--client` sigue andando y saltea el menú. Hostear y
entrar por IP están en Avanzado. **Esc** (Start) abre la pausa, que no frena la partida,
y **Tab** (Select) muestra la tabla.

- `scripts/menu/menu.gd` — las páginas del menú. El título del juego es provisorio: `TITLE`.
  "Refinería" es el escenario; el nombre de cada uno es `title` en su nivel.
- `scripts/menu/tabla.gd` — sala, marcador y resultados.
- `scripts/menu/ajustes.gd` — nombre, color, volumen y pantalla, en `user://ajustes.cfg`.
- `scripts/sala.gd` — nombres, listo, ping e inactivos. Lo decide el servidor.

Lo comprueba `check_sala.gd`. Para dos ventanas en la misma máquina, `--nombre X`.

### Palancas de red para medir sin recompilar

Tres banderas nuevas que **no tocan el protocolo**, o sea que se pueden probar
contra el servidor sin reenviarle el cliente a nadie:

| Bandera | Qué mueve | Hipótesis |
|---|---|---|
| `--display-offset 2` | dibuja el mundo 2 ticks atrás | ataca "el bot aparece en otro lado" |
| `--sin-input-broadcast` | corta la difusión de input a todos los peers | es la palanca de ancho de banda más grande |
| `--input-redundancy 3` | vuelve al valor de fábrica de netfox | baja el tráfico de subida ×3 |

```bash
PlatformerTest.exe -- --client 163.176.123.113 --display-offset 2 --diag
```

**Las dos primeras van juntas.** Apagar la difusión sin dar algo de retraso deja
a los rivales avanzando sin input y corrigiendo de golpe. Y `--display-offset`
tiene un costo real: netfox aplica el retraso también al personaje propio, o sea
33 ms de latencia visual sobre el propio input. Hay que jugar las dos y decidir.

El detalle de cada una está en ARQUITECTURA.md, sección *Palancas de red*.

Comprobaciones, todas headless salvo las `preview_`:

```bash
godot --headless --script res://scripts/check_geometry.gd
```

```bash
godot --headless --script res://scripts/check_rig.gd
```

```bash
godot --headless --script res://scripts/check_bullets.gd
```

```bash
godot --headless --script res://scripts/check_smoothing.gd
```

```bash
godot --headless --script res://scripts/check_history.gd
```

```bash
godot --headless --script res://scripts/check_weapons.gd
```

```bash
godot --headless --script res://scripts/check_weapon_switch.gd
```

```bash
godot --headless --script res://scripts/check_respawn.gd
```

```bash
godot --headless --script res://scripts/check_ladders.gd
```

```bash
godot --headless --script res://scripts/check_jetpack.gd
```

```bash
godot --headless --script res://scripts/check_reload.gd
```

```bash
godot --headless --script res://scripts/check_audio.gd
```

```bash
godot --headless --script res://scripts/check_match.gd
```

```bash
godot --headless --script res://scripts/check_gore.gd
```

```bash
godot --script res://scripts/preview_gore.gd -- --peaceful --windowed
```

```bash
godot --script res://scripts/preview_rig.gd
```

Las dos `preview_` van **sin** `--headless` y guardan un PNG: una con cada muerte del
modo gore, la otra con el personaje en varias poses. Hace falta además de las otras: el `z_index` que dejaba el brazo de atrás
detrás del escenario pasaba todas las cuentas y solo apareció mirando la imagen.

### Lo que quedó abierto

**Rubber-banding ocasional.** Medido sobre el WiFi real del usuario: 11 de 17
ventanas de 10 s sin ninguna corrección, y 6 con ráfagas de hasta 193 px. El
suavizado visual lo disimula pero no lo elimina.

La causa es la red: jitter de 40 ms de base con picos de 365 ms, medido con
handshakes TCP contra la instancia. **El siguiente paso es que el usuario pruebe
con cable**, no tocar más código. Si con cable sigue, la idea es corrección por
umbral (ignorar diferencias chicas en vez de corregir siempre).

### Medido 2026-08-29: no es el servidor

Se descartó la instancia con números, no por descarte. Con una partida de verdad
corriendo (1 persona + 5 bots, cliente exportado contra producción):

| | |
|---|---|
| CPU del servidor | user 18% mediana, **idle 73%**, mínimo 45% |
| CPU robada por el hipervisor | mediana 5%, p90 18%, máx 33% |
| Ritmo del servidor en toda la sesión | mínimo **59,1**, casi todo 59,9-60,0 (el piso del regulador es 54) |
| RTT visto por el cliente | mediana 50 ms, p90 97, p99 167 |

El servidor tiene 73% de núcleo libre y nunca perdió el ritmo. **La CPU robada
existe pero no alcanza**: con ese margen, un 18% de robo no explica que el RTT se
triplique.

Y el `--diag` del cliente muestra la cadena entera en una línea:

```
ROLLBACK  5-7 ticks  ->  0 correcciones
ROLLBACK 40-64 ticks ->  hasta 876 px de corrección
```

Lo decisivo es la comparación contra destinos que no tienen nada que ver con la
instancia (`tools/medir_jitter.py`, tres corridas intercaladas): **los picos de
100-300 ms aparecen también contra Cloudflare y contra Google** —una corrida a
Google llegó a 1137 ms—. Si el mismo jitter le pasa a tres destinos distintos, no
es de ninguno de los tres: es del tramo que comparten, o sea la conexión de casa.

Dos advertencias sobre esa medición, para no estirarla más de lo que dice:

- Es TCP a los puertos 22 y 443. El juego va por UDP 9000, que el camino puede
  tratar distinto.
- Una sola corrida no sirve: la primera versión de la herramienta medía un
  destino después del otro y dos corridas seguidas daban conclusiones opuestas,
  porque a cada destino le tocaba un tramo distinto de red. Ahora intercala. Es
  el mismo error que ya había pasado con `input_delay`.

**Lo que queda por hacer sigue siendo lo mismo: correr `tools/medir_jitter.py`
con cable y comparar contra la corrida con wifi.** Ahora es un solo comando.

**Actualización v0.9.0.** Una auditoría del código encontró varias causas de
corrección que no son la red. Una sola está arreglada y verificada:
`TickInterpolator.teleport()` no se llamaba nunca, así que cada salto de posición
—respawn, centrado de escalera— se dibujaba como un barrido con la cámara colgada.

Las demás siguen abiertas y están descriptas con su mecanismo en la sección *Qué
no está hecho* de ARQUITECTURA.md: `dead` y `_crouched` gatean la simulación sin
ser estado de rollback, `input.jump` es de flanco y la predicción lo repite, y la
cámara cuelga de `Visuals`.

**Y una se intentó, rompió el jetpack en producción y se revirtió**: gatear con
`is_fresh` lo que se agenda desde afuera del tick. Está documentado como callejón
sin salida en ARQUITECTURA.md, con la medición que lo prueba. La lección quedó en
el banco de pruebas: `check_jetpack` ahora fuerza un rollback profundo, porque un
listen server sin clientes rehace un solo tick por cuadro y no puede reproducir
lo que pasa contra un servidor de verdad.

La prueba con cable sigue siendo el siguiente paso, y ahora hay además tres
palancas que se pueden mover sin recompilar (ver más arriba).

Lo que sí se descartó midiendo, para no volver a buscar ahí:

- **No es el servidor.** Oracle con un solo jugador: carga 0,27, 6% de CPU, 10%
  de RAM. Tiene margen de sobra.
- **No es determinismo.** La misma maniobra `--ledge` contra un servidor local
  (RTT ~0) da errores de **6 px**; contra Oracle (RTT 50 ms), de **150-300 px**.
  Cliente y servidor simulan igual: lo que difiere es cuándo llega la
  información.
- **`input_delay` no ayuda de forma medible.** Probado con 0, 2 y 4 contra
  Oracle con la maniobra `--ledge`: la varianza entre corridas idénticas es
  mayor que la diferencia entre configuraciones. Es el segundo intento con el
  mismo resultado; la diferencia es que ahora la prueba **sí** ejercita
  mispredicción (el bot normal es predecible y el servidor le acierta siempre,
  así que la medición anterior no probaba nada).

Lo que queda de fondo es el jitter: rollbacks de 20 a 64 ticks (330 ms a 1 s).
Ningún suavizado los elimina, solo los disimula.

### Sobre las armas

Los números de balance (daño, cadencia, cargador, recarga, retroceso, radio de
explosión) están en `config/game_config.json` y **se cambian sin recompilar**.

El material de cada superficie del escenario se declara con una metadata `surface`
en el cuerpo (`"concreto"`, `"metal"`, `"madera"`, `"goma"`): decide a qué suena una
bala que le pega y un pie que la pisa, y qué tan lejos se escucha. La goma es el
material sigiloso. Ver `scripts/surface.gd`.
Esa es la razón de que las armas sean datos y no una escena cada una: en esta
etapa el ciclo de ajuste importa más que el polimorfismo.

Ojo con una relación que no es obvia y que ya me mordió: para que el retroceso
crezca sosteniendo el gatillo hace falta
`recoil_kick > recoil_recovery * cooldown_ticks`. Del lado equivocado, el arma
dispara siempre con el mismo desvío y no se nota que algo esté mal.
`check_weapons.gd` lo comprueba arma por arma.

Y una tercera, que solo se ve con armas lentas: el techo de vida del proyectil
sale de la velocidad y el alcance del arma, no es una constante. Con 120 ticks
fijos el cohete moría de viejo a 840 px de sus 1200 y desaparecía sin explotar ni
hacer daño. Si algún día agregás un arma más lenta todavía desde el JSON, el
techo se ajusta solo — pero `check_weapons.gd` lo comprueba igual, arma por arma.

Ojo con otra que costó encontrar: en la máquina que hostea,
`input.is_multiplayer_authority()` contesta **true para los bots también**,
porque el servidor es quien los maneja. Cualquier cosa que use esa pregunta para
decir "esto es mío" va a contestar que sí once veces con la partida llena. Para
"el personaje de la persona sentada acá" está `Player.is_local_player()`, que
compara el nombre del nodo contra el id propio. Ya rompió dos cosas: el cambio de arma por teclado y el cartel de HEADSHOT, que
se le encendía al que hostea con cada headshot de cada bot.
`check_weapon_switch.gd` cubre las dos.

F2 muestra en el HUD el estado del arma, el enfriamiento en ticks y el retroceso
acumulado en grados. `--diag` agrega por stdout una línea por explosión con a
cuánta gente alcanzó, que es la única forma de calibrar el radio: en el marcador,
un cohete que hiere a tres se ve igual que uno que hiere a uno.

### Diseñar un escenario

Cada escenario es un archivo en `scenes/levels/`, aparte de `main.tscn`, que solo tiene
la UI y la lógica de sesión. **Para sumar uno:**

1. Duplicar `plantilla.tscn` con otro nombre: letras, números y guiones bajos.
2. En la raíz, poner `title` (lo que se lee en la sala) y `size`.
3. Probarlo sin esperar la rotación: `-- --server --escenario nombre`.
4. Agregar el nombre a `server.levels` en `game_config.json`. Ese es el orden en que se
   juegan. Después, deploy: el archivo tiene que estar en el cliente de todos.

El fondo pintado y los faroles de la refinería (`Arte`) son de cada mapa: las
estructuras se dibujan donde están sus plataformas, así que otro escenario necesita las suyas. Con `painted` apagado, `Arte`
deja solo el cielo, el clima y los faroles, y sirve para cualquier medida.

Durante la partida, el ranking está arriba a la izquierda (`scripts/menu/ranking.gd`): los
diez primeros, con la fila propia en ámbar, y aparte si no entra. Arriba a la derecha van
curas, jetpack y arma.

**La Refinería que se juega es `refineria_v2` (4000 px de ancho).** Está en `server.levels` y
es la que trae `main.tscn`. Si se mueve una plataforma hay que volver a generar su arte. El
archivo sale de `planos/refineria_v2.py --nivel`, que lo escribe entero: **pisa lo que se haya
movido a mano en el editor.** `arena_01` es la Refinería anterior: no está en la rotación,
pero no se borra porque el generador copia sus recursos y varias pruebas la usan. Se abre con
`-- --server --escenario arena_01`.

`check_recorrido.gd` comprueba con la física de verdad que a todo piso se llegue y que de
todos se pueda salir. Un escenario nuevo se prueba con
`--script res://scripts/check_recorrido.gd -- nombre`.

El detalle del contrato está en [ARQUITECTURA.md](ARQUITECTURA.md), sección *Escenarios*.

Lo que hay adentro del nivel:

| Nodo | Qué es |
|---|---|
| `Geometry` | los cuerpos estáticos: piso, paredes, plataformas |
| `Ladders` | las escaleras, con su origen en la superficie a la que llevan |
| `Capsules` | `Node2D` con `capsula.gd`, apoyados en el piso y **de a pares en orden**: la primera con la segunda |
| `BarrelPoints` | un `Marker2D` por tacho explosivo, apoyado en el piso y lejos de las apariciones |
| `PrizePoints` | un `Marker2D` por arma fuerte, apoyado en el piso donde cueste llegar |
| `SpawnPoints` | un `Marker2D` por punto de aparición, **en orden** |
| `PickupPoints` | un `Marker2D` por lugar donde puede salir un jetpack |
| `Lights`, `Penumbra`, `Background` | la iluminación y el fondo |

El orden de los hijos de `SpawnPoints` importa: se reparten en ese orden,
alternando extremos, para que dos que entran juntos no aparezcan encimados.

Todo lo que hay en `Geometry` es una instancia de una pieza. **Se estiran
arrastrando las manijas naranjas** en el editor 2D, como un `ColorRect`; con Ctrl
apretado se sale de la grilla de 8 px. Eso lo da el addon `piezas`, que está en
`addons/piezas` y no hace nada más.

Hay cuatro presets en `scenes/pieces/`, y los cuatro son el mismo `block.tscn` con
otros valores por omisión — cualquiera se convierte en cualquier otro estirándolo y
cambiándole el material:

| Escena | Para qué |
|---|---|
| `pared.tscn` | parada, tapa la vista, ladrillo |
| `plataforma.tscn` | chata, **no** tapa la vista, chapa |
| `piso.tscn` | ancha, estructura, concreto |
| `cajon.tscn` | 64x64, madera; cobertura suelta |

Y en el Inspector:

| Propiedad | Qué hace |
|---|---|
| `size` | ancho y alto; de ahí salen colisión, dibujo y oclusor. Se estira con el mouse |
| `texture` | la superficie; se **repite**, no se estira, así que la escala del material no depende de cuánto mida el bloque |
| `texture_scale` | cuántos píxeles de mundo ocupa cada píxel de la imagen |
| `surface` | `concreto`, `metal`, `madera` o `goma`, de una lista |
| `blocks_sight` | si esconde a quien esté detrás; apagado en las plataformas |

**El arte va en dos lugares.** La textura de la pieza es la *superficie*: paredes,
pisos, plataformas. Lo que no es superficie —un cartel, una reja, un caño, una
mancha— va suelto como `Sprite2D` bajo el nodo `Decor` del nivel, sin colisión y
sin relación uno a uno con la geometría. Separarlos es lo que permite cambiar el
arte sin rehacer los niveles.

Las texturas de hoy son placeholders grises que genera
`tools/make_texture_placeholders.py`, en `resources/textures/`. **Son grises a
propósito:** el color se lo pone el material de cada pieza, así que una sola imagen
sirve para concreto, metal, madera y goma. Para reemplazarlas alcanza con pisar el
`.png` con uno del mismo nombre; tienen que ser **tileables sin costura**, cuadradas
y en escala de grises.

El nivel además declara su `size`, de donde salen los límites de la cámara. Es lo
único que hay que tocar para agrandar un mapa: antes estaba escrito a mano en
`player.tscn` y la cámara frenaba en el medio del nivel nuevo.
| `base_color` | el color del nivel; `Block.STRUCTURE` para suelo y paredes, y se omite en las plataformas |
| `one_way` | se atraviesa de abajo hacia arriba y frena por arriba |
| `casts_shadow` | si tapa la luz; encendido salvo que deje un pasillo entero en negro |

El material cambia cuánto se escuchan los pasos y los impactos, y tiñe el bloque
**en el editor**, así que la paleta se elige viendo lo que se va a jugar.

Si un punto de objeto queda demasiado cerca de uno de aparición, el nodo del
nivel muestra la advertencia en el editor: quien reaparezca ahí se lo lleva
puesto sin haberlo buscado.

Cada bloque proyecta sombra y las luces del nivel la calculan, así que debajo de
cada plataforma hay una banda oscura donde esconderse. Y el mismo bloque **tapa el
sonido y la vista**: un disparo detrás de una pared llega 11 dB más apagado, y al
rival que está detrás no lo ves — queda su silueta en la última posición conocida
por 350 ms. La geometría que dibujás decide qué se ve y qué se escucha.

Y **la oscuridad esconde, pero solo a distancia**: a un rival lejos de toda
lámpara no se lo ve, y alejarse de una lo va borrando de a poco — al que tenés al
lado se lo ve siempre, esté como esté la luz. Las zonas oscuras no se dibujan aparte,
son las que dejan las lámparas del nivel contando las sombras, así que **mover una
lámpara mueve un escondite** — iluminar un rincón es cerrarlo. Es la propiedad del
mapa que más cambia el juego por píxel movido.

Una plataforma **no** esconde a nadie aunque frene balas: es la casilla
`blocks_sight` de la pieza, apagada en las doce plataformas y encendida en el suelo
y las paredes. Esconderse se entiende detrás de una pared, no debajo de un piso.

El fog es de cliente: no toca la red. El detalle de por qué, y qué costaría
hacerlo autoritativo, está en [ARQUITECTURA.md](ARQUITECTURA.md). **Ninguna plataforma del
mapa está en `one_way` todavía**: cambiar por dónde se pasa es una decisión tuya.
Y no hay forma de bajarse a propósito atravesándola —eso necesita estado de
rollback—, así que se desciende por el borde o por escalera.

Lo que viene se agrega a la pieza y aparece en todos los mapas de una vez: el
arte por material.

**Los mapas son parte del binario**, así que tocar uno obliga a subir la versión y
reenviar el cliente. Cambiar el orden o sacar uno de la rotación no: alcanza con el JSON
del servidor.

### Arte de la refinería (rama `arte-refineria`)

Para regenerarlo después de mover plataformas (`<tmp>` es cualquier carpeta fuera
del proyecto; `media` es la capa de estructuras):

```bash
blender -b --factory-startup -P tools/arte/render_refineria.py -- <tmp> media
python tools/arte/pixelar.py <tmp> 2 media
```

Eso es para `arena_01`. Para la Refinería actual, lo mismo con `media_v2 interior_v2` en lugar de `media`: están
modeladas en `tools/arte/refineria_v2.py` y leen `refineria_v2.tscn`. Después, reimportar.

Se eligió el grano grueso (2 px); el fino se descartó. Las texturas de
`resources/textures/` ya no se ven en `arena_01`: las reemplaza `block_skin.gd`.

El personaje, las armas y el jetpack salen de `tools/arte/personaje.py` con los mismos
dos comandos, cambiando `media` por la parte (`p_cabeza`, `w_rifle`…).

La tipografía sale de `python tools/arte/fuente.py`; después hay que reimportar.

### Ideas mencionadas y no hechas

- Ayuda de puntería y vibración para el joystick
- Nombres sobre los personajes: están en la tabla, no en el mundo. Hay que cuidar que no
  delaten a alguien escondido
- Indicador en el borde de pantalla apuntando al rival, que con la cámara
  siguiendo a cada uno se pierde de vista
- Separar versión de protocolo de versión de build, para no tener que reenviar
  el cliente por cambios cosméticos

---

## Cómo trabajar acá

Lo que aprendí a los golpes en esta sesión, en orden de importancia:

**Medir antes y después, siempre.** Varias hipótesis mías que sonaban sólidas
resultaron falsas al medirlas. Las conclusiones sin número no valen.

**Repetir las corridas antes de concluir.** La medición de `input_delay` dio
"69% de mejora" en una corrida y desapareció al repetirla tres veces: la
varianza entre corridas idénticas era mayor que la diferencia entre
configuraciones. Casi documento un resultado inexistente.

**Verificar que la prueba ejercita lo que dice ejercitar.** Al agrandar el mapa
los bots dejaron de cruzarse y las pruebas seguían "pasando" sin combate. Un 0
en una métrica puede significar que todo anda o que nada se está ejecutando.

**Decir cuando algo no se pudo comprobar.** `input_redundancy` está en 10 sin
evidencia de que ayude; queda documentado como tal, no como mejora.

Los comentarios del código explican **por qué**, no qué. Hay varios que
documentan callejones sin salida —por ejemplo por qué el origen de la bala no
sale del historial de posiciones— justamente para que nadie los reintente.
