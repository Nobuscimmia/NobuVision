@echo off
rem Modalita' SVILUPPO: compila in debug e avvia con hot reload.
rem La prima compilazione richiede ~1-2 minuti: la finestra dell'app
rem si apre alla fine. Premi "r" qui per ricaricare le modifiche, "q" per uscire.
set PATH=C:\Users\andre\flutter\bin;%PATH%
cd /d "%~dp0"
flutter run -d windows
pause
