# ClickFish — Demo educativa en dos máquinas

ClickFish es un laboratorio de concienciacion para enseñar como un falso CAPTCHA puede llevar a ejecutar una accion no deseada y provocar un impacto visual tipo ransomware.

> Proyecto educativo y controlado.  
> No está pensado para usarse fuera de entornos autorizados de clase/laboratorio.

---

## Estructura limpia del proyecto

Este repositorio contiene solo codigo fuente y scripts necesarios:

```text
ClickFish/
├─ assets/
│  └─ icons/
│     └─ applicationpgpencrypted_92766.ico
├─ CONFIGURAR_IP_INSTRUCTOR.bat
├─ CONSTRUIR_APPS.bat
├─ INICIAR_PANEL.bat
├─ IP_INSTRUCTOR.txt
├─ LIMPIAR_PUERTOS.bat
├─ PREPARAR_ESCENARIO_DEMO.ps1
├─ clickfish_victima.py
├─ exfil.ps1
├─ exfil_server.py
├─ launch_panel.py
├─ requirements.txt
├─ README.md
└─ .gitignore
```

No se suben al repo:

```text
dist/
build/
exfil_logs/
reports/
__pycache__/
*.spec
*.log
```

---

## Aplicaciones finales

Al compilar se generan dos ejecutables:

```text
ClickFish_Atacante.exe
ClickFish_Victima.exe
```

### Máquina atacante / instructor

Ejecuta:

```text
ClickFish_Atacante.exe
```

Esta app abre:

- servidor HTTP del CAPTCHA;
- servidor TCP de eventos;
- panel de control;
- generacion automática de `captcha_demo.html`;
- generacion automática del payload educativo.

### Máquina víctima

Ejecuta:

```text
ClickFish_Victima.exe
```

Esta app permite:

1. preparar archivos de demostracion;
2. abrir el CAPTCHA;
3. limpiar completamente la demo.

---

## Flujo de uso recomendado

### 1. En la máquina atacante

Edita o configura la IP del instructor:

```bat
CONFIGURAR_IP_INSTRUCTOR.bat
```

Luego ejecuta:

```bat
ClickFish_Atacante.exe
```

El panel quedará esperando eventos.

### 2. En la máquina víctima

Ejecuta:

```bat
ClickFish_Victima.exe
```

Pulsa:

```text
1) Preparar archivos de demostracion
2) Abrir CAPTCHA de la demo
```

Cuando se complete el CAPTCHA, se copiará el codigo al portapapeles.  
La víctima pulsa `Windows + R`, pega y ejecuta.

---

## Restauracion y limpieza

La limpieza se realiza desde:

```text
ClickFish_Victima.exe → Restaurar y limpiar demo completa
```

o desde el panel/ventana de impacto si la demo está activa.

La limpieza elimina:

- archivos `.encrypted` creados por la demo;
- archivos originales de demostracion;
- carpetas de escenario si quedan vacías;
- nota de rescate;
- manifiestos temporales;
- fondo de pantalla de la demo;
- asociacion/icono `.encrypted` si la logica de restauracion está activa.

No borra archivos reales que no estén registrados en el manifiesto de ClickFish.

---

## Compilar en Windows

Desde la carpeta del proyecto:

```bat
CONSTRUIR_APPS.bat
```

Requisitos:

- Windows 10/11;
- Python 3 instalado;
- conexion a internet para instalar `pyinstaller` si no está instalado.

El resultado queda en:

```text
dist/
├─ ClickFish_Atacante.exe
├─ ClickFish_Victima.exe
├─ IP_INSTRUCTOR.txt
└─ LIMPIAR_PUERTOS.bat
```

Para entregar a compañeros, normalmente basta con copiar:

```text
ClickFish_Atacante.exe
ClickFish_Victima.exe
IP_INSTRUCTOR.txt
```

---

## Subir limpio a GitHub

Antes de subir:

```powershell
Remove-Item -Recurse -Force build, dist, exfil_logs, reports -ErrorAction SilentlyContinue
```

Después:

```bash
git init
git add .
git commit -m "Version limpia ClickFish demo dos máquinas"
git branch -M main
git remote add origin URL_DE_TU_REPO
git push -u origin main
```

---

## Notas de seguridad del laboratorio

- El escenario de archivos se crea previamente con `PREPARAR_ESCENARIO_DEMO.ps1`.
- La demo solo procesa archivos registrados por ClickFish.
- El panel recibe eventos para explicar el impacto de forma visual.
- Las credenciales mostradas son simuladas.
- El objetivo es concienciacion, no daño real.
