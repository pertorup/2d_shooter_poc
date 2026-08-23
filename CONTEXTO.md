# Contexto de trabajo

Estado del proyecto para retomar la conversación en otra sesión. La explicación
técnica del netcode está aparte, en [ARQUITECTURA.md](ARQUITECTURA.md).

**Última versión desplegada: v0.4.7** · en el árbol: v0.5.0 (sin desplegar)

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
| `--jetpack` | todos arrancan con jetpack, y se les repone al reaparecer |
| `--ledge` | maniobra fija: tirarse por el borde e ir y venir contra la plataforma |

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
- Seis slots de arma (teclas 1 a 6) con cinco armas y el sexto libre: pistola,
  SMG, escopeta, rifle y lanzacohetes, cada una con su cargador, su cadencia, su
  recarga y su retroceso. Munición de reserva infinita a propósito: hay que
  recargar, pero todavía no hay que administrar munición
- Mapa 2560×1200 con nueve plataformas
- Personaje armado como rig por partes (`scenes/player_rig.tscn`), preparado
  para sprites y skins. Todavía son rectángulos: no hay arte ni animaciones.

Comprobaciones, todas headless salvo la última:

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
godot --script res://scripts/preview_rig.gd
```

La última va **sin** `--headless` y guarda un PNG con el personaje en cinco
poses. Hace falta además de las otras: el `z_index` que dejaba el brazo de atrás
detrás del escenario pasaba todas las cuentas y solo apareció mirando la imagen.

### Lo que quedó abierto

**Rubber-banding ocasional.** Medido sobre el WiFi real del usuario: 11 de 17
ventanas de 10 s sin ninguna corrección, y 6 con ráfagas de hasta 193 px. El
suavizado visual lo disimula pero no lo elimina.

La causa es la red: jitter de 40 ms de base con picos de 365 ms, medido con
handshakes TCP contra la instancia. **El siguiente paso es que el usuario pruebe
con cable**, no tocar más código. Si con cable sigue, la idea es corrección por
umbral (ignorar diferencias chicas en vez de corregir siempre).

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

### Ideas mencionadas y no hechas

- Nombres de jugador (hoy el marcador se identifica solo por color)
- Reserva de munición y pickups (hoy la reserva es infinita a propósito)
- Sonidos y fogonazo: los enganches están, los assets no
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
