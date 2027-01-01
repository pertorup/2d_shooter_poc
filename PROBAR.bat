@echo off
rem Abre el juego en esta maquina, directo del proyecto y sin exportar nada.
rem
rem   PROBAR.bat        pregunta que abrir
rem   PROBAR.bat 1      vos solo contra bots
rem   PROBAR.bat 2      dos ventanas: una hostea y la otra se conecta
rem   PROBAR.bat 3      modo prueba: solo contra bots y arranca directo, sin esperar
rem
rem Lo que se agregue atras se le pasa al juego: PROBAR.bat 3 --jetpack --arsenal
rem
rem En 1 y 2, Enter marca listo; si no, la partida arranca sola a los 50 segundos. F1 abre los ajustes y el modo gore.
setlocal
set "GODOT=D:\Godot\Godot_v4.7.1-stable_win64.exe"
set "JUEGO=%~dp0."

if not exist "%GODOT%" (
    echo No encuentro Godot en %GODOT%
    echo Corregi la linea "set GODOT" de este archivo.
    pause
    exit /b 1
)

set "MODO=%~1"
if not defined MODO (
    echo  1  Jugar solo contra bots
    echo  2  Dos ventanas, para probar la red
    echo  3  Modo prueba: contra bots, arranca directo
    choice /c 123 /n /m "Elegi 1, 2 o 3: "
    if errorlevel 3 (set "MODO=3") else if errorlevel 2 (set "MODO=2") else (set "MODO=1")
)

rem Recien clonado faltan los recursos importados y el juego no abre.
if not exist "%JUEGO%\.godot\imported" (
    echo Importando recursos, solo la primera vez...
    "%GODOT%" --headless --path "%JUEGO%" --import
)

if "%MODO%"=="2" goto dos
if "%MODO%"=="3" goto prueba

start "" "%GODOT%" --path "%JUEGO%" -- --server %2 %3 %4 %5
exit /b 0

:prueba
start "" "%GODOT%" --path "%JUEGO%" -- --server --directo %2 %3 %4 %5
exit /b 0

:dos
start "" "%GODOT%" --path "%JUEGO%" -- --server --windowed
rem Un respiro para que el servidor ya este escuchando.
ping -n 4 127.0.0.1 >nul
start "" "%GODOT%" --path "%JUEGO%" -- --client 127.0.0.1 --windowed
exit /b 0
