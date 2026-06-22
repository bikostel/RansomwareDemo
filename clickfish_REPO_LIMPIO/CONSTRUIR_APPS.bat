@echo off
setlocal
cd /d "%~dp0"
title ClickFish Demo Kit - Construir apps atacante/victima

echo Instalando dependencias de construccion...
py -m pip install -r requirements.txt
py -m pip install pyinstaller

echo.
echo Limpiando builds anteriores...
if exist build rmdir /S /Q build
if exist dist rmdir /S /Q dist

echo.
echo Construyendo ClickFish_Atacante.exe...
py -m PyInstaller ^
  --noconfirm ^
  --clean ^
  --onefile ^
  --windowed ^
  --name ClickFish_Atacante ^
  --add-data "exfil.ps1;." ^
  --add-data "exfil_server.py;." ^
  --add-data "assets\icons\applicationpgpencrypted_92766.ico;assets\icons" ^
  launch_panel.py

echo.
echo Construyendo ClickFish_Victima.exe...
py -m PyInstaller ^
  --noconfirm ^
  --clean ^
  --onefile ^
  --windowed ^
  --name ClickFish_Victima ^
  --add-data "PREPARAR_ESCENARIO_DEMO.ps1;." ^
  --add-data "IP_INSTRUCTOR.txt;." ^
  clickfish_victima.py

if exist dist (
  copy /Y IP_INSTRUCTOR.txt dist\IP_INSTRUCTOR.txt >nul
  copy /Y LIMPIAR_PUERTOS.bat dist\LIMPIAR_PUERTOS.bat >nul
)

echo.
echo ============================================
echo BUILD COMPLETADO
echo ============================================
echo En dist tendras:
echo   ClickFish_Atacante.exe  ^(panel y servidor^)
echo   ClickFish_Victima.exe   ^(preparar y abrir CAPTCHA^)
echo.
echo Uso en dos maquinas:
echo   1. ATACANTE: ejecutar ClickFish_Atacante.exe
echo   2. VICTIMA: ejecutar ClickFish_Victima.exe
echo   3. En victima: preparar archivos y abrir CAPTCHA
echo.
if "%CI%"=="" pause
