@echo off
rem Doble clic para abrir Win Juicer. El script pide permisos de administrador
rem por su cuenta; -ExecutionPolicy Bypass evita que la politica de ejecucion
rem de PowerShell lo bloquee.
rem Abierto desde dentro del zip, Windows solo saca este archivo: falta el resto.
if exist "%~dp0WinJuicer.ps1" if exist "%~dp0src\Engine.ps1" goto run
echo.
echo   Falta el resto de Win Juicer: has abierto WinJuicer.cmd sin extraer el zip.
echo   Haz clic derecho en WinJuicer.zip, elige "Extraer todo" y abre WinJuicer.cmd
echo   desde la carpeta nueva.
echo.
pause
exit /b 1
:run
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0WinJuicer.ps1" %*
if errorlevel 1 pause
rem Un codigo negativo: PowerShell no llego a abrir el script.
if %errorlevel% lss 0 pause
