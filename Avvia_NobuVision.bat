@echo off
rem Avvia NobuVision: usa l'exe gia' compilato (istantaneo).
rem Se manca, lo compila prima (ci vogliono un paio di minuti).
cd /d "%~dp0"
set EXE=build\windows\x64\runner\Release\nobuvision.exe

if exist "%EXE%" (
    start "" "%EXE%"
    exit /b
)

echo L'app non e' ancora compilata: la compilo ora, attendi qualche minuto...
set PATH=C:\Users\andre\flutter\bin;%PATH%
call flutter build windows --release
if exist "%EXE%" (
    start "" "%EXE%"
) else (
    echo.
    echo ERRORE: la compilazione non e' riuscita. Controlla i messaggi sopra.
    pause
)
