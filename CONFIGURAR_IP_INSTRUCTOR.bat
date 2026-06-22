@echo off
setlocal
cd /d "%~dp0"
title Configurar IP Instructor

REM ============================================================
REM CONFIGURAR_IP_INSTRUCTOR.bat
REM Cambia la IP usada por launch_panel.py / ClickFishPanel.exe.
REM El panel lee IP_INSTRUCTOR.txt en cada arranque y regenera:
REM   - exfil_payload.ps1
REM   - captcha_demo.html
REM   - COMANDO_VICTIMA_DEMO.txt
REM ============================================================

echo IP actual:
type IP_INSTRUCTOR.txt 2>nul
echo.

set /p IP=Nueva IP del instructor: 

REM Si no se escribe nada, no tocamos la configuracion actual.
if "%IP%"=="" (
  echo No se ha cambiado nada.
  pause
  exit /b
)

REM Validacion basica de formato IPv4 usando PowerShell.
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "if ('%IP%' -match '^(25[0-5]|2[0-4]\d|1?\d?\d)(\.(25[0-5]|2[0-4]\d|1?\d?\d)){3}$') { exit 0 } else { exit 1 }"

if errorlevel 1 (
  echo.
  echo IP no valida: %IP%
  echo Ejemplo valido: 192.168.1.40
  pause
  exit /b 1
)

REM Guardamos la IP en el archivo que lee el panel.
echo %IP%> IP_INSTRUCTOR.txt
echo.
echo IP guardada en IP_INSTRUCTOR.txt: %IP%

REM Si ya existe un EXE construido, copiamos tambien la config a dist.
if exist dist\ClickFishPanel.exe (
  copy /Y IP_INSTRUCTOR.txt dist\IP_INSTRUCTOR.txt >nul
  echo Tambien copiada a dist\IP_INSTRUCTOR.txt
)

echo.
echo Cierra y vuelve a abrir INICIAR_PANEL.bat o ClickFishPanel.exe.
pause
