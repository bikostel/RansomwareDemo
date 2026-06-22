@echo off
setlocal
cd /d "%~dp0"
title ClickFish Demo Kit - Limpiar Puertos

REM Cierra procesos que ocupen los puertos de la demo.
REM Sirve cuando una ejecucion anterior se queda bloqueando 4444 o 8080.

echo Cerrando procesos que usen los puertos 4444 y 8080...
echo.

for %%P in (4444 8080) do (
  for /f "tokens=5" %%A in ('netstat -ano -p tcp ^| findstr ":%%P"') do (
    if not "%%A"=="0" (
      echo Puerto %%P ocupado por PID %%A. Cerrando...
      taskkill /PID %%A /F >nul 2>nul
    )
  )
)

echo.
echo Limpieza finalizada.
pause
