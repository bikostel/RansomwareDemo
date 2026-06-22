@echo off
setlocal
cd /d "%~dp0"
title ClickFish Demo Kit - Iniciar Panel

REM Arranca el panel usando la IP indicada en IP_INSTRUCTOR.txt.
REM Si quieres cambiarla, ejecuta antes CONFIGURAR_IP_INSTRUCTOR.bat.

echo Iniciando ClickFish Demo Kit...
echo.
echo IP fija configurada:
type IP_INSTRUCTOR.txt 2>nul
echo.

REM Modo desarrollo: ejecuta launch_panel.py con Python.
py launch_panel.py

pause
