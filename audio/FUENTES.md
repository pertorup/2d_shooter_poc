# De dónde sale cada sonido

| Carpeta | Origen |
|---|---|
| `shot/`, `blast/`, `impact/` | grabaciones reales CC0, editadas con `tools/make_audio_grabado.py` |
| `loop/` (jetpack) | sintetizado por la misma herramienta |
| `reload/`, `step/`, `loot/` y los golpes de `shot/` (hacha, motosierra, cuchilla, katana, lanzallamas), más `loop/fuego` y `loop/lanzallamas` | placeholders sintetizados con `tools/make_audio_placeholders.py` |

## Grabaciones

Las tres son **CC0** (dominio público): uso comercial permitido y sin atribución
obligatoria. Los originales no están en el repositorio porque pesan 200 MB.

- **The Free Firearm Sound Library**, `Prepared SFX Library.7z` (194 MB):
  https://opengameart.org/content/the-free-firearm-sound-library
- **Red Library**, del archivo de USC Cinema / Sunset Editorial (FLAC sueltos, todos a
  una misma carpeta): https://archive.org/details/Red_Library_Explosions y las
  colecciones `Red_Library_Impacts`, `Red_Library_Metal`, `Red_Library_Crashes` y
  `Red_Library_Guns_Misc`
- **75 CC0 breaking / falling / hit sfx**, `sfx_breaking_and_falling.zip`:
  https://opengameart.org/content/75-cc0-breaking-falling-hit-sfx

| Sonido | Grabación |
|---|---|
| `pistola_fire*` | Walther PPQ, 9 mm (`X_39P`), 3 tomas |
| `smg_fire*` | PPSh, 7.62x25 (`P_30P`), 4 tomas |
| `escopeta_fire*` | Benelli Nova, calibre 12 (`O_21P`), 2 tomas |
| `rifle_fire*` | AK-47, 7.62x39 (`C_28P`), 4 tomas |
| `rocket_fire*` | la Nova a menos de media velocidad, más un motor sintetizado |
| `explosion*` | R09-53, R09-48 y R30-06, con el ataque de la Nova y un subgrave sintetizado |
| `impact/concreto*` | golpes de piedra (`rock_*`) sobre R27-17 |
| `impact/metal*` | golpes de chapa (`metal_hit_*`) sobre R16-31 |
| `impact/madera*` | hachazos en una puerta (R27-18) y astillas (`wood_*`) |
| `impact/goma*` | bolsas de arena (R28-56) |
| `impact/metal_rebote*` | rebotes de R18-10, sin el disparo |

No son balas pegando en cada material: no hay grabaciones libres de eso. El chasquido
del concreto, el metal y la madera es el comienzo de un disparo real del AK-47.

Para regenerarlos, con los originales descomprimidos:

    python tools/make_audio_grabado.py "<...>/Prepared SFX Library" "<carpeta de los FLAC>" "<carpeta de los bfh1_*.ogg>"

El segundo exacto de cada toma y la mezcla de cada arma están en `SHOTS`, `BLASTS`
e `IMPACTS`, dentro de la herramienta.
