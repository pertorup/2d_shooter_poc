# Exporta, sube el servidor a Oracle, reinicia el servicio y empaqueta el cliente.
#
# Uso:
#   .\deploy.ps1              exporta servidor + cliente, deploya y arma el zip
#   .\deploy.ps1 -SoloServidor  omite el cliente (iteración rápida sobre el server)
#
# Antes de correrlo, subí la versión en scripts/version.gd: el servidor rechaza
# a cualquier cliente que no coincida, así que ambos lados salen de esta corrida.

param(
    [string]$Ip      = "163.176.123.113",
    [string]$KeyPath = "D:\Bajados\ssh-key-2026-08-01.key",
    [string]$User    = "ubuntu",
    [string]$Godot   = "D:\Godot\Godot_v4.7.1-stable_win64_console.exe",
    [switch]$SoloServidor
)

$ErrorActionPreference = "Stop"
$proj = $PSScriptRoot

function Paso($texto) { Write-Host "`n=== $texto ===" -ForegroundColor Cyan }
function Morir($texto) { Write-Host "FALLO: $texto" -ForegroundColor Red; exit 1 }

# --- versión -----------------------------------------------------------------
$versionFile = Join-Path $proj "scripts\version.gd"
$match = Select-String -Path $versionFile -Pattern 'CURRENT: String = "([^"]+)"'
if (-not $match) { Morir "no pude leer la versión de $versionFile" }
$version = $match.Matches[0].Groups[1].Value
Write-Host "Desplegando version $version" -ForegroundColor Green

# --- exportar ----------------------------------------------------------------
# --- huella del build ---------------------------------------------------------
# Se escribe ANTES de exportar, asi servidor y cliente de este deploy comparten
# la misma y cualquier binario de otro deploy queda detectado. Sin esto, en alfa
# —donde no se sube el numero de version en cada cambio— un cliente viejo pasa
# el control de version y despues falla de formas indescifrables.
# Va en un .gd y no en un archivo suelto: los sueltos no entran en el paquete
# exportado salvo que se los incluya a mano, y un script se compila siempre.
$buildId = (Get-Date).ToUniversalTime().ToString("yyyyMMdd-HHmmss")
$buildFile = Join-Path $proj "scripts\build_id.gd"
# Se fija la codificacion en las DOS puntas, y no es prolijidad: sin la de
# lectura, Get-Content interpreta el archivo como ANSI y al escribirlo lo vuelve a
# codificar como UTF-8, asi que cada deploy corrompia un poco mas los acentos de
# los comentarios ("exportacion" -> "exportaciA³n" -> "exportaciAƒA³n"). Se
# encontro despues de tres deploys, con el archivo ya ilegible. El const ID es
# ASCII y nunca se rompio, asi que el juego seguia funcionando: por eso pudo pasar
# tanto tiempo sin que se note.
#
# [!] Se usa .NET y no Get-Content/Set-Content porque este script tiene que correr
# en Windows PowerShell 5.1, que es el que trae Windows y el que se abre por
# defecto. El valor "utf8NoBOM" de -Encoding **solo existe en PowerShell 7**: en
# 5.1 el deploy aborta antes de exportar nada con "No se puede hacer coincidir el
# nombre de identificador utf8NoBOM". Y el "UTF8" que si acepta 5.1 escribe BOM,
# que es lo que hay que evitar. WriteAllText con UTF8Encoding($false) da UTF-8 sin
# BOM en las dos versiones, y ademas no agrega salto de linea final, que es lo que
# hacia -NoNewline.
$original = [System.IO.File]::ReadAllText($buildFile)
$actualizado = $original -replace 'const ID := "[^"]*"', "const ID := `"$buildId`""
[System.IO.File]::WriteAllText($buildFile, $actualizado, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "Build $version+$buildId" -ForegroundColor Green

Paso "Exportando servidor Linux"
& $Godot --path $proj --headless --export-release "Linux Servidor" 2>&1 | Select-String "^ERROR"
$server = Join-Path $proj "builds\linux-servidor\platformer-server.x86_64"
if (-not (Test-Path $server)) { Morir "no se genero el binario del servidor" }

if (-not $SoloServidor) {
    Paso "Exportando cliente Windows"
    & $Godot --path $proj --headless --export-release "Windows Cliente" 2>&1 | Select-String "^ERROR"
    $client = Join-Path $proj "builds\windows-cliente\PlatformerTest.exe"
    if (-not (Test-Path $client)) { Morir "no se genero el ejecutable del cliente" }
}

# --- subir y reiniciar -------------------------------------------------------
# Sube a un nombre temporal y recién ahí para el servicio: el archivo en uso no
# se puede sobreescribir ("Text file busy") y así la caída dura un segundo.
Paso "Subiendo servidor a $Ip"
scp -i $KeyPath -o StrictHostKeyChecking=accept-new $server "${User}@${Ip}:/home/$User/platformer-server.new"
if ($LASTEXITCODE -ne 0) { Morir "falló el scp" }

# El servidor lee el JSON de al lado del binario, y sus valores son los que
# mandan en la partida: sin subirlo, editarlo local no cambia nada en Oracle.
Paso "Subiendo configuracion"
$config = Join-Path $proj "config\game_config.json"
if (-not (Test-Path $config)) { Morir "no encontre $config" }
scp -i $KeyPath $config "${User}@${Ip}:/home/$User/game_config.json"
if ($LASTEXITCODE -ne 0) { Morir "fallo el scp de la configuracion" }

# Una instancia por partida, cada una en su puerto. La lista sale del mismo JSON
# que usa el juego, asi no puede quedar desincronizada.
$direccion = (Get-Content $config -Raw | ConvertFrom-Json).server.address
if ($direccion -ne $Ip) { Morir "server.address es '$direccion' y se esta desplegando en '$Ip': el menu del cliente conectaria a otro lado" }
$puertos = (Get-Content $config -Raw | ConvertFrom-Json).server.match_ports
if (-not $puertos) { Morir "no encontre server.match_ports en la configuracion" }
$unidades = ($puertos | ForEach-Object { "platformer@$_" }) -join " "
Write-Host "  partidas: $($puertos -join ', ')"

Paso "Reiniciando servicios"
$remoto = @"
sudo systemctl daemon-reload
sudo systemctl stop $unidades
mv /home/$User/platformer-server.new /home/$User/platformer-server.x86_64
chmod +x /home/$User/platformer-server.x86_64
sudo systemctl start $unidades
sleep 7
systemctl is-active $unidades
"@
$estado = ssh -i $KeyPath "${User}@${Ip}" $remoto
$activas = @($estado | Where-Object { $_ -match "^active" }).Count
if ($activas -ne $puertos.Count) {
    Morir "levantaron $activas de $($puertos.Count) partidas"
}
Write-Host "  $activas partidas activas"

# --- verificar ---------------------------------------------------------------
Paso "Verificando version en el servidor"
# Se filtra por linea de netcheck y con el patron estricto vX.Y.Z. Con una
# partida llena el log trae muchas mas lineas (y las de netcheck incluyen ids de
# balas), asi que ni mirar solo las ultimas ni un patron flojo alcanzan.
#
# Dos cosas que hacen falta y que no son obvias:
#
# 1. Hay que preguntar por la unidad **instanciada** ("platformer@9000"), no por
#    "platformer" a secas. Las partidas corren como unidades de plantilla y
#    journalctl -u platformer no las matchea: devuelve el log del servicio viejo
#    sin instanciar, que quedo muerto pero con lineas en el journal. Asi el
#    deploy "verificaba" contra un servidor que ya no existe, y daba por bueno
#    cualquier despliegue.
#
# 2. Hay que mirar solo lo emitido **despues** del reinicio, y esperar a que
#    salga. netcheck loguea cada 60 ticks; leyendo antes de la primera linea
#    nueva, la ultima que hay es la del proceso anterior — o sea la version
#    vieja, que es justo el falso negativo que se busca evitar.
$reportada = ""
foreach ($unidad in ($puertos | ForEach-Object { "platformer@$_" })) {
    $reportada = ""
    foreach ($intento in 1..12) {
        $log = ssh -i $KeyPath "${User}@${Ip}" `
            "journalctl -u $unidad --no-pager --since '-25 seconds' | grep netcheck | grep -o 'v[0-9]\+\.[0-9]\+\.[0-9]\+' | tail -1"
        $reportada = if ($null -eq $log) { "" } else { "$log".Trim() }
        if ($reportada -ne "") { break }
        Start-Sleep -Seconds 2
    }

    if ($reportada -ne "v$version") {
        $detalle = if ($reportada -eq "") { "(no reporto version en 25s)" } else { "'$reportada'" }
        Morir "$unidad reporta $detalle pero esperabamos 'v$version'"
    }
    Write-Host "  $unidad corriendo $reportada"
}
Write-Host "Servidor corriendo $reportada" -ForegroundColor Green

# --- empaquetar cliente ------------------------------------------------------
if (-not $SoloServidor) {
    Paso "Empaquetando cliente"

    # El JSON viaja junto al ejecutable: es de donde el juego lo lee, y asi el
    # que recibe el zip lo tiene a mano para editarlo.
    Copy-Item $config (Join-Path $proj "builds\windows-cliente\game_config.json") -Force

    # La IP a la que conecta el menu sale del JSON (server.address).
    $bat = Join-Path $proj "builds\windows-cliente\JUGAR.bat"
    @"
@echo off
rem Abre el juego. JUGAR, en el menu, conecta al servidor dedicado. Version $version
rem
rem Los valores del juego estan en game_config.json, aca al lado.
rem Ojo: en una partida mandan los del servidor, asi que editar el tuyo solo
rem cambia algo si vos hosteas. Para ajustar en vivo, F1 adentro del juego.

start "" "%~dp0PlatformerTest.exe"
"@ | Set-Content -Path $bat -Encoding ASCII

    $zip = Join-Path $proj "builds\PlatformerTest-cliente-v$version.zip"
    Remove-Item $zip -ErrorAction SilentlyContinue
    Compress-Archive -Path (Join-Path $proj "builds\windows-cliente\*") -DestinationPath $zip -CompressionLevel Optimal
    $mb = [math]::Round((Get-Item $zip).Length / 1MB, 1)
    Write-Host "Cliente listo para enviar: $zip ($mb MB)" -ForegroundColor Green
}

Write-Host "`nDeploy de la version $version completo." -ForegroundColor Green
