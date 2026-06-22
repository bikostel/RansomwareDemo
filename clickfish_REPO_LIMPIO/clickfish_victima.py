#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
ClickFish Víctima - lanzador simple para laboratorio.

Esta app prepara el escenario educativo de la máquina víctima,
abre el CAPTCHA de laboratorio y puede limpiar todos los archivos creados por la demo.
"""

import os
import subprocess
import sys
import threading
import webbrowser
import tkinter as tk
from tkinter import messagebox

APP_TITLE = "ClickFish Víctima - Demo educativa"
DEFAULT_ATTACKER_IP = "192.168.1.40"
HTTP_PORT = 8080
IP_CONFIG_FILE = "IP_INSTRUCTOR.txt"


def app_dir():
    if getattr(sys, "frozen", False):
        return os.path.dirname(sys.executable)
    return os.path.dirname(os.path.abspath(__file__))


def read_ip():
    path = os.path.join(app_dir(), IP_CONFIG_FILE)
    if os.path.exists(path):
        try:
            value = open(path, "r", encoding="utf-8", errors="replace").read().strip()
            if value:
                return value
        except OSError:
            pass
    return DEFAULT_ATTACKER_IP


def run_ps1(script_name):
    path = os.path.join(app_dir(), script_name)
    if not os.path.exists(path):
        raise FileNotFoundError(path)
    cmd = ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", path]
    kwargs = {"capture_output": True, "text": True}
    if os.name == "nt":
        kwargs["creationflags"] = subprocess.CREATE_NO_WINDOW
    return subprocess.run(cmd, **kwargs)


class VictimApp(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title(APP_TITLE)
        self.geometry("620x430")
        self.resizable(False, False)
        self.configure(bg="#0b0b0d")
        self.ip_var = tk.StringVar(value=read_ip())
        self.status_var = tk.StringVar(value="Listo. Primero prepara el escenario y luego abre el CAPTCHA.")
        self.build_ui()

    def label(self, parent, text, size=10, weight="normal", color="#f5f5f5", bg=None, **kw):
        return tk.Label(parent, text=text, font=("Segoe UI", size, weight), fg=color, bg=bg or parent.cget("bg"), **kw)

    def build_ui(self):
        header = tk.Frame(self, bg="#7f0000", height=86)
        header.pack(fill="x")
        header.pack_propagate(False)
        self.label(header, "CLICKFISH VÍCTIMA", 22, "bold", "#ffffff", bg="#7f0000").pack(anchor="w", padx=24, pady=(16,0))
        self.label(header, "Lanzador simple de la máquina víctima para la demo", 10, "normal", "#ffd4d4", bg="#7f0000").pack(anchor="w", padx=26)

        body = tk.Frame(self, bg="#0b0b0d")
        body.pack(fill="both", expand=True, padx=24, pady=22)

        self.label(body, "IP del equipo atacante / instructor", 10, "bold", "#ff4a4a").pack(anchor="w")
        ip_entry = tk.Entry(body, textvariable=self.ip_var, font=("Consolas", 14), bg="#16161a", fg="#ffffff", insertbackground="#ffffff", relief="flat")
        ip_entry.pack(fill="x", pady=(6, 14), ipady=8)

        btn1 = tk.Button(body, text="1) Preparar archivos de demostracion", command=self.prepare, bg="#222831", fg="#ffffff", activebackground="#333a45", activeforeground="#ffffff", relief="flat", font=("Segoe UI Semibold", 11), pady=10)
        btn1.pack(fill="x", pady=5)

        btn2 = tk.Button(body, text="2) Abrir CAPTCHA de la demo", command=self.open_captcha, bg="#9b0000", fg="#ffffff", activebackground="#c00000", activeforeground="#ffffff", relief="flat", font=("Segoe UI Semibold", 11), pady=10)
        btn2.pack(fill="x", pady=5)

        btn3 = tk.Button(body, text="Restaurar y limpiar demo completa", command=self.clean, bg="#1f2937", fg="#ffffff", activebackground="#374151", activeforeground="#ffffff", relief="flat", font=("Segoe UI Semibold", 10), pady=8)
        btn3.pack(fill="x", pady=(14,5))

        self.label(body, "Uso recomendado: en la máquina atacante abre ClickFish_Atacante.exe. En la víctima abre esta app, prepara archivos y abre el CAPTCHA.", 9, "normal", "#a7a7a7", wraplength=560, justify="left").pack(anchor="w", pady=(12, 0))
        tk.Label(body, textvariable=self.status_var, bg="#0b0b0d", fg="#e5e7eb", font=("Segoe UI", 9), wraplength=560, justify="left").pack(anchor="w", pady=(16, 0))

    def prepare(self):
        self.status_var.set("Preparando escenario de víctima...")
        threading.Thread(target=self._run_prepare, daemon=True).start()

    def _run_prepare(self):
        try:
            r = run_ps1("PREPARAR_ESCENARIO_DEMO.ps1")
            msg = (r.stdout or "")[-1200:] or "Escenario preparado."
            self.status_var.set(msg)
        except Exception as e:
            self.status_var.set(f"Error preparando escenario: {e}")

    def open_captcha(self):
        ip = self.ip_var.get().strip() or DEFAULT_ATTACKER_IP
        url = f"http://{ip}:{HTTP_PORT}/captcha_demo.html"
        try:
            with open(os.path.join(app_dir(), IP_CONFIG_FILE), "w", encoding="utf-8") as f:
                f.write(ip + "\n")
        except OSError:
            pass
        webbrowser.open(url)
        self.status_var.set(f"CAPTCHA abierto: {url}")

    def clean(self):
        self.status_var.set("Limpiando escenario local...")
        threading.Thread(target=self._run_clean, daemon=True).start()

    def _run_clean(self):
        """
        Limpieza local integrada, sin script externo.

        Elimina únicamente archivos registrados por ClickFish y deja la víctima
        como antes de preparar la demo.
        """
        ps = '$ErrorActionPreference = "SilentlyContinue"\n\n$demoDir = Join-Path $env:TEMP "ClickFishDemo"\n$preparedManifest = Join-Path $demoDir "prepared_demo_files.json"\n$encryptedManifest = Join-Path $demoDir "encrypted_manifest.json"\n$desktop = [Environment]::GetFolderPath("Desktop")\n\n$paths = @()\n\nfunction Add-PathSafe([string]$p) {\n    if (-not [string]::IsNullOrWhiteSpace($p)) {\n        $script:paths += [string]$p\n    }\n}\n\nif (Test-Path -LiteralPath $encryptedManifest) {\n    try {\n        $raw = Get-Content -LiteralPath $encryptedManifest -Raw\n        if (-not [string]::IsNullOrWhiteSpace($raw)) {\n            $items = @($raw | ConvertFrom-Json)\n            foreach ($e in $items) {\n                foreach ($p in @($e.original_path)) { Add-PathSafe $p }\n                foreach ($p in @($e.path)) { Add-PathSafe $p }\n                foreach ($enc in @($e.encrypted_path)) {\n                    if ($enc -and (Test-Path -LiteralPath $enc)) {\n                        Remove-Item -LiteralPath $enc -Force\n                        Write-Host "Borrado .encrypted:" $enc\n                    }\n                }\n            }\n        }\n    } catch {}\n}\n\nif (Test-Path -LiteralPath $preparedManifest) {\n    try {\n        $raw = Get-Content -LiteralPath $preparedManifest -Raw\n        if (-not [string]::IsNullOrWhiteSpace($raw)) {\n            $items = @($raw | ConvertFrom-Json)\n            foreach ($e in $items) {\n                if ($e.created_by_clickfish -eq $true) {\n                    foreach ($p in @($e.path)) { Add-PathSafe $p }\n                }\n            }\n        }\n    } catch {}\n}\n\n$paths = $paths | Where-Object { $_ -and $_.Trim() -ne "" } | Select-Object -Unique\n\nforeach ($p in $paths) {\n    $enc = "$p.encrypted"\n    if (Test-Path -LiteralPath $enc) {\n        Remove-Item -LiteralPath $enc -Force\n        Write-Host "Borrado .encrypted:" $enc\n    }\n\n    if (Test-Path -LiteralPath $p) {\n        try {\n            $item = Get-Item -LiteralPath $p -Force\n            $item.Attributes = [System.IO.FileAttributes]::Archive\n            Remove-Item -LiteralPath $p -Force\n            Write-Host "Borrado original demo:" $p\n        } catch {\n            Write-Host "No se pudo borrar:" $p\n        }\n    }\n}\n\n$note = Join-Path $desktop "LEAME_SU_ARCHIVOS_HAN_SIDO_CIFRADOS.txt"\nif (Test-Path -LiteralPath $note) {\n    Remove-Item -LiteralPath $note -Force\n    Write-Host "Nota de rescate borrada."\n}\n\n$folders = @("Clientes","Facturas","Proyectos","RRHH","Informes","Fotos_Evento")\nforeach ($f in $folders) {\n    $dir = Join-Path $desktop $f\n    if (Test-Path -LiteralPath $dir) {\n        try {\n            $remaining = @(Get-ChildItem -LiteralPath $dir -Force)\n            if ($remaining.Count -eq 0) {\n                Remove-Item -LiteralPath $dir -Force\n                Write-Host "Carpeta vacía borrada:" $dir\n            }\n        } catch {}\n    }\n}\n\nRemove-Item -LiteralPath $encryptedManifest -Force\nRemove-Item -LiteralPath $preparedManifest -Force\n\nWrite-Host "Limpieza completa de la demo finalizada."'
        try:
            cmd = ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps]
            kwargs = {"capture_output": True, "text": True}
            if os.name == "nt":
                kwargs["creationflags"] = subprocess.CREATE_NO_WINDOW
            r = subprocess.run(cmd, **kwargs)
            msg = (r.stdout or r.stderr or "")[-1400:] or "Limpieza finalizada."
            self.status_var.set(msg)
        except Exception as e:
            self.status_var.set(f"Error limpiando demo: {e}")


if __name__ == "__main__":
    VictimApp().mainloop()
