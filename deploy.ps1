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

Paso "Reiniciando servicio"
$remoto = @"
sudo systemctl stop platformer
mv /home/$User/platformer-server.new /home/$User/platformer-server.x86_64
chmod +x /home/$User/platformer-server.x86_64
sudo systemctl start platformer
sleep 6
systemctl is-active platformer
"@
$estado = ssh -i $KeyPath "${User}@${Ip}" $remoto
if ($LASTEXITCODE -ne 0 -or $estado -notmatch "active") { Morir "el servicio no volvio a levantar" }

# --- verificar ---------------------------------------------------------------
Paso "Verificando version en el servidor"
$log = ssh -i $KeyPath "${User}@${Ip}" "journalctl -u platformer --no-pager -n 5 | grep -o 'v[0-9][^ ]*' | tail -1"
if ($log.Trim() -ne "v$version") {
    Morir "el servidor reporta '$($log.Trim())' pero esperabamos 'v$version'"
}
Write-Host "Servidor corriendo $($log.Trim())" -ForegroundColor Green

# --- empaquetar cliente ------------------------------------------------------
if (-not $SoloServidor) {
    Paso "Empaquetando cliente"

    # Los --tune salen leidos de tuning.gd, no escritos a mano: asi el .bat
    # siempre arranca con los defaults de verdad y sirve como lista editable de
    # los parametros disponibles.
    $tuningFile = Join-Path $proj "scripts\tuning.gd"
    $defaults = Select-String -Path $tuningFile -Pattern '^var (\w+): float = ([\d.]+)'
    $tuneArgs = ($defaults | ForEach-Object {
        $n = $_.Matches[0].Groups[1].Value
        $v = [double]$_.Matches[0].Groups[2].Value
        "--tune $n=$([math]::Round($v))"
    }) -join " "
    Write-Host "  parametros en el .bat: $($defaults.Count)"

    # Se reescribe en cada deploy para que la IP y los defaults nunca queden viejos.
    $bat = Join-Path $proj "builds\windows-cliente\JUGAR.bat"
    @"
@echo off
rem Conecta al servidor dedicado. Version $version
rem
rem Los valores de abajo son los que trae el juego de fabrica. Editalos y volve
rem a abrir para probar otra configuracion; los cambios se aplican a TODOS los
rem jugadores de la partida, igual que el panel de F1.
rem
rem Para jugar con los valores que ya esten en curso en el servidor, borra todo
rem lo que va despues de la IP.

start "" "%~dp0PlatformerTest.exe" -- --client $Ip $tuneArgs
"@ | Set-Content -Path $bat -Encoding ASCII

    $zip = Join-Path $proj "builds\PlatformerTest-cliente-v$version.zip"
    Remove-Item $zip -ErrorAction SilentlyContinue
    Compress-Archive -Path (Join-Path $proj "builds\windows-cliente\*") -DestinationPath $zip -CompressionLevel Optimal
    $mb = [math]::Round((Get-Item $zip).Length / 1MB, 1)
    Write-Host "Cliente listo para enviar: $zip ($mb MB)" -ForegroundColor Green
}

Write-Host "`nDeploy de la version $version completo." -ForegroundColor Green
