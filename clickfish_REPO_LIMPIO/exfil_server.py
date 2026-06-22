#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
ClickFish Lab - panel ejecutivo para demostraciones autorizadas.

Objetivo del panel:
- Recibir eventos del laboratorio por TCP.
- Guardarlos en JSON para auditoría.
- Traducir datos técnicos a mensajes claros para clientes no técnicos.
- Mantener una pestaña técnica con el dato bruto para el instructor.

Este archivo no ejecuta acciones en los equipos cliente. Solo escucha, clasifica y muestra
los eventos que envía el script de demostración.
"""

import base64
import csv
import json
import os
import queue
import socket
import threading
from collections import Counter, defaultdict
from datetime import datetime
import tkinter as tk
from tkinter import ttk, filedialog, messagebox

APP_TITLE = "ClickFish Lab | Panel atacante"
LOG_DIR = "exfil_logs"
REPORT_DIR = "reports"

SEVERITY = {
    "demo_start": "critical",
    "system_info": "low",
    "user_context": "medium",
    "file_metadata": "medium",
    "network": "high",
    "processes": "medium",
    "persistence_check": "critical",
    "persistence_simulated": "critical",
    "credentials_simulated": "critical",
    "credentials_exposed": "critical",
    "screenshot_simulated": "medium",
    "screen_capture_simulated": "high",
    "network_discovery_simulated": "high",
    "files_encrypted": "critical",
    "ransom_note_created": "critical",
    "ransomware_window_shown": "critical",
    "payment_attempt": "medium",
    "ransomware_start": "critical",
    "payload_downloaded": "critical",
    "payload_executed": "critical",
    "payload_error": "high",
    "demo_complete": "critical",
}

EVENT_LABELS = {
    "demo_start": "Inicio de la ejecución",
    "system_info": "Identidad del equipo",
    "user_context": "Contexto del usuario",
    "file_metadata": "Documentos visibles",
    "network": "Contexto interno visible",
    "processes": "Herramientas visibles",
    "persistence_check": "Riesgo de volver después",
    "persistence_simulated": "Riesgo de repetición",
    "credentials_simulated": "Credenciales expuestas",
    "credentials_exposed": "Credenciales expuestas",
    "screenshot_simulated": "Riesgo de captura de pantalla",
    "screen_capture_simulated": "Riesgo de captura de pantalla",
    "network_discovery_simulated": "Riesgo de expansión",
    "files_encrypted": "Archivos bloqueados",
    "ransom_note_created": "Nota de rescate creada",
    "ransomware_window_shown": "Pantalla de rescate mostrada",
    "payment_attempt": "Interacción con pago",
    "ransomware_start": "Inicio de simulación ransomware",
    "payload_downloaded": "Payload visual descargado",
    "payload_executed": "Payload visual ejecutado",
    "payload_error": "Error de payload visual",
    "demo_complete": "Demo finalizada",
}

IMPACT_TEXT = {
    "demo_start": "La ejecución inicial ya permite identificar usuario, equipo y contexto.",
    "system_info": "El atacante obtiene identidad del equipo, sistema operativo y versión.",
    "user_context": "Se expone el usuario y rutas locales útiles para perfilar el equipo.",
    "file_metadata": "Se identifican nombres y ubicaciones de archivos de interés sin leer su contenido.",
    "network": "La demo muestra que, tras confiar en el CAPTCHA, también puede quedar visible contexto interno de la empresa.",
    "processes": "Se puede saber qué herramientas usa el empleado y preparar engaños más creíbles.",
    "persistence_check": "La demo muestra que el problema podría continuar más allá del primer clic.",
    "persistence_simulated": "Se muestra el riesgo de persistencia sin crearla en el equipo.",
    "credentials_simulated": "Credenciales de ejemplo para visualizar el impacto de robo de claves.",
    "credentials_exposed": "Credenciales de ejemplo visibles para explicar el impacto al negocio.",
    "screenshot_simulated": "Una captura de pantalla podría revelar correos, chats o documentos.",
    "screen_capture_simulated": "Se muestra el riesgo de captura visual sin tomar imágenes reales.",
    "network_discovery_simulated": "Una primera víctima puede abrir la puerta a más equipos o áreas de la organización.",
    "files_encrypted": "Archivos impactados por la demo de cifrado reversible.",
    "ransom_note_created": "Se ha creado la nota de rescate en el escritorio.",
    "ransomware_window_shown": "La pantalla de rescate ya es visible para el usuario.",
    "payment_attempt": "El usuario ha interactuado con la pantalla de pago.",
    "ransomware_start": "Se inicia la parte visual de ransomware de la demostración.",
    "payload_downloaded": "Se descarga el componente visual de demostración.",
    "payload_executed": "Se ejecuta el componente visual de demostración.",
    "payload_error": "No se pudo usar el componente visual y se usó el flujo alternativo.",
    "demo_complete": "Cadena de demostración finalizada.",
}

RISK_POINTS = {"low": 1, "medium": 3, "high": 6, "critical": 10}
SEV_ES = {"critical": "CRÍTICO", "high": "ALTO", "medium": "MEDIO", "low": "BAJO"}


def ensure_dirs():
    """Crea las carpetas donde se guardan logs e informes."""
    os.makedirs(LOG_DIR, exist_ok=True)
    os.makedirs(REPORT_DIR, exist_ok=True)


def now_iso():
    """Fecha/hora legible para mostrar en el panel y nombrar logs."""
    return datetime.now().strftime("%Y-%m-%d %H:%M:%S")


def safe_json_loads(text):
    """Convierte JSON a objeto Python; si falla, devuelve el texto original."""
    try:
        return json.loads(text)
    except Exception:
        return text


def decode_payload(data):
    """Decodifica el campo data recibido en Base64+JSON."""
    if data is None:
        return {}
    try:
        raw = base64.b64decode(data).decode("utf-8", errors="replace")
        return safe_json_loads(raw)
    except Exception:
        return data


def as_list(value):
    """Normaliza valores: None -> [], lista -> lista, valor simple -> [valor]."""
    if value is None:
        return []
    return value if isinstance(value, list) else [value]


def short_join(values, limit=4):
    """Une valores en una frase corta para que quepan en la vista ejecutiva."""
    items = [str(v) for v in as_list(values) if str(v).strip()]
    if not items:
        return "No detectado"
    extra = max(0, len(items) - limit)
    text = ", ".join(items[:limit])
    return text + (f" y {extra} más" if extra else "")


def build_summary(event):
    """Crea una frase corta para la línea temporal."""
    t = event.get("type", "")
    d = event.get("data", {})
    if not isinstance(d, dict):
        return str(d)[:180]
    if t in ("credentials_exposed", "credentials_simulated"):
        examples = d.get("credentials") or d.get("examples") or []
        return f"{len(examples)} credenciales o accesos mostrados"
    if t == "files_encrypted":
        return f"{d.get('count', 0)} archivos bloqueados"
    if t == "ransomware_window_shown":
        return f"Pantalla de rescate visible · ID {d.get('payment_id','N/D')}"
    if t == "payment_attempt":
        return f"Interacción con pago · ID {d.get('payment_id','N/D')}"
    if t == "network":
        return "Contexto interno de empresa visible"
    if t == "file_metadata":
        return f"{d.get('total_items', 0)} archivos localizados por nombre y ruta"
    if t == "processes":
        return "Herramientas de trabajo visibles"
    if t == "user_context":
        return f"Usuario {d.get('username','?')} · perfil local expuesto"
    if t == "system_info":
        return d.get("os", "Sistema identificado")
    return IMPACT_TEXT.get(t, json.dumps(d, ensure_ascii=False)[:180])


def event_findings(event):
    """
    Traduce un evento técnico en evidencias entendibles por negocio.

    Cada item devuelto tiene:
    - area: bloque visual del panel.
    - title: qué se ha visto.
    - value: evidencia concreta.
    - impact: por qué importa.
    - severity: nivel para colorear.
    """
    t = event.get("type", "")
    d = event.get("data", {}) if isinstance(event.get("data"), dict) else {}
    sev = event.get("severity", "low")
    host = event.get("host", "N/D")
    user = event.get("user", "N/D")
    out = []

    def add(area, title, value, impact, severity=None):
        out.append({
            "area": area,
            "title": title,
            "value": value,
            "impact": impact,
            "severity": severity or sev,
            "time": event.get("timestamp", ""),
            "host": host,
            "user": user,
            "type": t,
        })

    if t == "system_info":
        add("Equipo", "Equipo identificado", d.get("computer_name", host),
            "Permite personalizar el engaño y saber qué activo ha caído.", "medium")
        add("Equipo", "Sistema operativo", d.get("os", "N/D"),
            "Ayuda a elegir técnicas compatibles con ese Windows.", "medium")
        add("Equipo", "Fabricante/modelo", f"{d.get('manufacturer','N/D')} {d.get('model','')}".strip(),
            "Revela si es portátil corporativo, sobremesa o máquina virtual.", "low")
    elif t == "user_context":
        add("Usuario", "Usuario expuesto", d.get("username", user),
            "El atacante ya puede asociar la ejecución a una persona real.", "high")
        add("Usuario", "Rutas personales visibles", short_join([d.get("desktop"), d.get("documents")], 2),
            "Muestra dónde buscar documentos de trabajo sin necesidad de permisos especiales.", "medium")
        add("Usuario", "Dominio o grupo de trabajo", d.get("userdomain", "N/D"),
            "Puede indicar pertenencia a entorno corporativo.", "medium")
    elif t == "file_metadata":
        files = as_list(d.get("files"))
        names = [f.get("name") for f in files if isinstance(f, dict)]
        add("Documentos", "Archivos localizados", f"{d.get('total_items', len(files))} nombres detectados",
            "Aunque no se lea contenido, nombres de documentos pueden revelar clientes, proyectos o información sensible.", "high")
        if names:
            add("Documentos", "Ejemplos visibles", short_join(names, 6),
                "Sirve para enseñar al cliente que el simple nombre de archivo ya puede comprometer privacidad.", "high")
    elif t == "network":
        add("Red", "Direcciones IP del equipo", short_join(d.get("ip_addresses"), 5),
            "Permite ubicar el equipo dentro de la red y preparar reconocimiento interno.", "high")
        add("Red", "DNS detectados", short_join(d.get("dns_servers"), 4),
            "Los DNS pueden revelar infraestructura interna o servicios corporativos.", "high")
        routes = as_list(d.get("default_routes"))
        if routes:
            route_text = short_join([f"{r.get('interface','?')} → {r.get('next_hop','?')}" for r in routes if isinstance(r, dict)], 3)
            add("Red", "Puerta de salida", route_text,
                "Indica por dónde sale el tráfico y qué segmento de red usa el equipo.", "high")
    elif t == "processes":
        sample = as_list(d.get("sample"))
        names = [p.get("name") for p in sample if isinstance(p, dict)]
        add("Aplicaciones", "Procesos visibles", f"{d.get('count', 0)} procesos detectados",
            "Un atacante puede inferir navegador, herramientas abiertas y posibles defensas.", "medium")
        if names:
            add("Aplicaciones", "Ejemplos de procesos", short_join(names, 8),
                "Ayuda a explicar que no solo importan archivos: también se ve qué está usando el usuario.", "medium")
    elif t == "persistence_check":
        run_entries = as_list(d.get("hkcu_run_entries_sample"))
        add("Persistencia", "Ubicaciones de arranque revisadas", "Startup y claves Run del usuario",
            "Son puntos típicos donde un atacante intentaría volver a ejecutarse tras reiniciar.", "critical")
        if run_entries:
            add("Persistencia", "Entradas de arranque existentes", short_join([r.get("name") for r in run_entries if isinstance(r, dict)], 6),
                "Permite detectar software que arranca con el usuario y posibles lugares de abuso.", "high")
    elif t in ("credentials_exposed", "credentials_simulated"):
        creds = as_list(d.get("credentials") or d.get("examples"))
        add("Credenciales", "Accesos expuestos en la demo", f"{len(creds)} credenciales o accesos",
            "Es el impacto más fácil de entender: una contraseña reutilizada puede abrir correo, VPN, ERP o Wi-Fi.", "critical")
        for c in creds[:5]:
            if isinstance(c, dict):
                add("Credenciales", c.get("source", "Acceso"), c.get("url") or c.get("service") or c.get("status") or "Simulado",
                    c.get("risk") or "Riesgo de acceso no autorizado a servicios internos.", "critical")
    elif t in ("screenshot_simulated", "screen_capture_simulated"):
        add("Pantalla", "Riesgo de captura visual", d.get("message", "Captura simulada"),
            "Correos, chats, documentos y paneles internos podrían quedar visibles en una captura real.", "high")
    elif t == "network_discovery_simulated":
        hosts = as_list(d.get("hosts"))
        add("Movimiento lateral", "Equipos internos ilustrados", f"{len(hosts)} activos de ejemplo",
            "Sirve para explicar cómo una infección inicial puede convertirse en reconocimiento de la red.", "high")
        for h in hosts[:5]:
            if isinstance(h, dict):
                add("Movimiento lateral", h.get("ip", "Host interno"), h.get("role", "activo"),
                    h.get("risk", "Posible punto de expansión dentro de la red."), "high")
    elif t == "files_encrypted":
        add("Ransomware", "Archivos bloqueados", str(d.get("count", 0)),
            "Impacto directo en continuidad de negocio: documentos de trabajo dejan de estar disponibles.", "critical")
        files = as_list(d.get("files"))
        names = [os.path.basename(f.get("original", "")) for f in files if isinstance(f, dict)]
        if names:
            add("Ransomware", "Ejemplos de archivos afectados", short_join(names, 8),
                "Mostrar nombres concretos aumenta la percepción real del riesgo.", "critical")
    elif t == "ransom_note_created":
        add("Ransomware", "Nota de rescate creada", d.get("path", "Escritorio"),
            "El usuario ve una prueba tangible del impacto del engaño inicial.", "critical")
    elif t == "ransomware_window_shown":
        add("Ransomware", "Pantalla de rescate visible", d.get("payment_id", "ID no indicado"),
            "Impacto visual inmediato para concienciación y formación.", "critical")
    elif t == "payment_attempt":
        add("Interacción", "Intento de pago o interacción", d.get("payment_id", "N/D"),
            "Mide si la persona interactúa con la pantalla de rescate.", "high")
    else:
        add("Actividad", EVENT_LABELS.get(t, t), build_summary(event),
            IMPACT_TEXT.get(t, "Evento recibido desde el laboratorio."), sev)

    return out


class ExfilServer:
    """Servidor TCP que recibe los eventos del laboratorio."""

    def __init__(self, host="0.0.0.0", port=4444):
        """Inicializa el receptor TCP sin crear interfaz gráfica."""
        self.host = host
        self.port = port
        self.running = False
        self.server_socket = None
        self.event_queue = queue.Queue()
        self.events = []
        self.lock = threading.Lock()

        ensure_dirs()

    def start(self):
        """Abre el puerto TCP y atiende conexiones entrantes."""
        self.running = True
        self.server_socket = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.server_socket.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.server_socket.bind((self.host, self.port))
        self.server_socket.listen(25)
        while self.running:
            try:
                client, addr = self.server_socket.accept()
                threading.Thread(target=self.handle_client, args=(client, addr), daemon=True).start()
            except OSError:
                break
            except Exception as exc:
                self.event_queue.put({"internal_error": str(exc)})

    def stop(self):
        """Cierra el socket al cerrar la ventana."""
        self.running = False
        try:
            if self.server_socket:
                self.server_socket.close()
        except Exception:
            pass

    def handle_client(self, client_socket, address):
        """Lee un paquete JSON completo, lo normaliza y lo envía al panel."""
        chunks = []
        try:
            while True:
                data = client_socket.recv(65536)
                if not data:
                    break
                chunks.append(data)
            raw = b"".join(chunks).decode("utf-8", errors="replace").strip()
            if not raw:
                return
            packet = json.loads(raw)
            event = self.normalize_packet(packet, address)
            self.store_event(event)
            self.event_queue.put(event)
        except Exception as exc:
            self.event_queue.put({
                "timestamp": now_iso(),
                "type": "parse_error",
                "severity": "high",
                "host": address[0] if address else "unknown",
                "user": "unknown",
                "summary": f"No se pudo procesar un paquete: {exc}",
                "data": {"error": str(exc)}
            })
        finally:
            try:
                client_socket.close()
            except Exception:
                pass

    def normalize_packet(self, packet, address):
        """Unifica nombres de campos para que el panel funcione con eventos antiguos y nuevos."""
        event_type = packet.get("type") or packet.get("dataType") or "unknown"
        payload = decode_payload(packet.get("data"))
        severity = (packet.get("severity") or SEVERITY.get(event_type, "low")).lower()
        event = {
            "timestamp": packet.get("timestamp") or now_iso(),
            "source_ip": address[0] if address else packet.get("source_ip", "unknown"),
            "host": packet.get("host") or packet.get("computer") or "unknown",
            "user": packet.get("user") or "unknown",
            "type": event_type,
            "label": EVENT_LABELS.get(event_type, event_type),
            "severity": severity,
            "impact": IMPACT_TEXT.get(event_type, "Evento recibido desde el laboratorio."),
            "data": payload,
        }
        event["summary"] = build_summary(event)
        return event

    def store_event(self, event):
        """Guarda cada evento en disco para poder revisarlo después."""
        with self.lock:
            self.events.append(event)

        filename = f"{event['timestamp'].replace(':','-').replace(' ','_')}_{event['host']}_{event['type']}.json"
        safe_name = "".join(c for c in filename if c.isalnum() or c in "._-")
        with open(os.path.join(LOG_DIR, safe_name), "w", encoding="utf-8") as f:
            json.dump(event, f, indent=2, ensure_ascii=False)




class Dashboard(tk.Tk):
    """Interfaz visual completamente rediseñada tipo producto premium.

    La lógica de recepción se mantiene intacta. Esta clase solo cambia la experiencia visual:
    - sin Notebook clásico;
    - navegación lateral propia;
    - cards custom;
    - timeline visual;
    - mapa dinámico en Canvas;
    - modo presentación real.
    """

    C = {
        # Paleta enterprise: sobria, clara y orientada a dirección. Sin estética gamer.
        "bg": "#0b1220",
        "bg2": "#111827",
        "panel": "#172033",
        "panel2": "#1f2937",
        "panel3": "#334155",
        "stroke": "#26364d",
        "stroke2": "#3b4b63",
        "text": "#f8fafc",
        "soft": "#d7e0ec",
        "muted": "#94a3b8",
        "muted2": "#64748b",
        "cyan": "#60a5fa",
        "cyan2": "#0ea5e9",
        "pink": "#ef4444",      # se conserva la clave para compatibilidad, pero ahora es rojo de riesgo
        "violet": "#818cf8",
        "red": "#dc2626",
        "orange": "#f59e0b",
        "green": "#22c55e",
        "yellow": "#eab308",
        "black": "#0b1220",
        "glass": "#162133",
        "glass2": "#1f2a3d",
        "white_card": "#eef4fb",
        "ink": "#111827",
    }

    SEV_ACCENT = {
        "critical": "#ff245e",
        "high": "#ff9f1c",
        "medium": "#35f6ff",
        "low": "#31ff8a",
    }

    NAV_ITEMS = [
        ("executive", "RESUMEN", "Lo importante"),
        ("assets", "CONTRASEÑAS / ARCHIVOS", "Resultados visibles"),
        ("evidence", "RIESGO", "Consecuencias claras"),
        ("timeline", "HISTORIA", "Qué ocurrió"),
        ("tech", "TÉCNICO", "Solo instructor"),
    ]

    def __init__(self, server):
        super().__init__()
        self.server = server
        self.title("ClickFish // Panel atacante - credenciales y archivos cifrados")
        self.geometry("1680x940")
        self.minsize(1280, 760)
        self.configure(bg=self.C["bg"])

        self.events = []
        self.findings = []
        self.hosts = defaultdict(lambda: {"events": 0, "risk": 0, "last": "", "user": "", "types": Counter()})
        self.type_counter = Counter()
        self.severity_counter = Counter()
        self.credentials = []
        self.files = []
        self.files_locked = 0
        self.current_page = "executive"
        self.presentation_mode = False
        self.autoscroll = True
        self._normal_geometry = None
        self._sidebar_visible = True
        self.selected_event = None
        self.pulse = 0

        self._setup_global_style()
        self._build_shell()
        self.bind("<F11>", lambda e: self.toggle_presentation(force=not self.presentation_mode))
        self.bind("<Escape>", lambda e: self.toggle_presentation(force=False))
        self.protocol("WM_DELETE_WINDOW", self.on_close)

        threading.Thread(target=self.server.start, daemon=True).start()
        self.after(180, self.poll_events)
        self.after(90, self.animate)

    def _setup_global_style(self):
        style = ttk.Style(self)
        style.theme_use("clam")
        style.configure("Vertical.TScrollbar", background=self.C["panel2"], troughcolor=self.C["bg"], arrowcolor=self.C["cyan"], bordercolor=self.C["bg"])

    # ---------- helpers visuales ----------
    def label(self, parent, text="", size=10, weight="normal", color=None, bg=None, **kw):
        font = ("Segoe UI", size, weight) if weight != "black" else ("Segoe UI Black", size)
        w = tk.Label(parent, text=text, fg=color or self.C["text"], bg=bg or parent.cget("bg"), font=font, **kw)
        return w

    def pill(self, parent, text, color=None, fg="#07030f", padx=10):
        bg = color or self.C["cyan"]
        f = tk.Frame(parent, bg=bg)
        self.label(f, text=text, size=8, weight="bold", color=fg, bg=bg, padx=padx, pady=3).pack()
        return f

    def clear(self, frame):
        for child in frame.winfo_children():
            child.destroy()

    def panel(self, parent, bg=None, border=None):
        return tk.Frame(parent, bg=bg or self.C["glass"], highlightthickness=1, highlightbackground=border or self.C["stroke"])

    def action_button(self, parent, text, command, primary=False):
        bg = self.C["pink"] if primary else self.C["panel2"]
        fg = "#ffffff" if primary else self.C["soft"]
        active = self.C["cyan"] if primary else self.C["panel3"]
        b = tk.Button(parent, text=text, command=command, bg=bg, fg=fg, activebackground=active,
                      activeforeground="#ffffff" if primary else "#ffffff", bd=0, relief="flat",
                      font=("Segoe UI Semibold", 10), padx=14, pady=10, cursor="hand2")
        return b

    def stat_card(self, parent, key, title, value="0", hint="", accent=None):
        accent = accent or self.C["cyan"]
        outer = tk.Frame(parent, bg=self.C["bg2"])
        card = self.panel(outer, bg=self.C["glass"], border=self.C["stroke"])
        card.pack(fill="both", expand=True)
        tk.Frame(card, bg=accent, height=4).pack(fill="x")
        body = tk.Frame(card, bg=self.C["glass"])
        body.pack(fill="both", expand=True, padx=18, pady=14)
        self.label(body, title.upper(), size=8, weight="bold", color=accent, bg=self.C["glass"]).pack(anchor="w")
        v = tk.StringVar(value=value)
        self.card_vars[key] = v
        self.label(body, textvariable=v, size=28, weight="black", color=self.C["text"], bg=self.C["glass"]).pack(anchor="w", pady=(1, 0))
        self.label(body, hint, size=9, color=self.C["muted"], bg=self.C["glass"], wraplength=210, justify="left").pack(anchor="w")
        return outer

    # ---------- shell ----------
    def _build_shell(self):
        self.root_shell = tk.Frame(self, bg=self.C["bg"])
        self.root_shell.pack(fill="both", expand=True)

        self.sidebar = tk.Frame(self.root_shell, bg=self.C["black"], width=230)
        self.sidebar.pack(side="left", fill="y")
        self.sidebar.pack_propagate(False)

        self.main = tk.Frame(self.root_shell, bg=self.C["bg2"])
        self.main.pack(side="left", fill="both", expand=True)

        self._build_sidebar()
        self._build_header()
        self._build_kpis()
        self._build_pages()
        self.show_page("executive")

    def _build_sidebar(self):
        top = tk.Frame(self.sidebar, bg=self.C["black"])
        top.pack(fill="x", padx=22, pady=(22, 18))
        self.label(top, "CLICKFISH", size=21, weight="black", color=self.C["text"], bg=self.C["black"]).pack(anchor="w")
        self.label(top, "CLIENT AWARENESS DEMO", size=8, weight="bold", color=self.C["cyan"], bg=self.C["black"]).pack(anchor="w", pady=(4, 0))

        status = self.panel(self.sidebar, bg="#0a0614", border="#28193f")
        status.pack(fill="x", padx=18, pady=(0, 18))
        self.status_canvas = tk.Canvas(status, height=88, bg="#0a0614", highlightthickness=0)
        self.status_canvas.pack(fill="x", padx=10, pady=10)

        self.nav_frame = tk.Frame(self.sidebar, bg=self.C["black"])
        self.nav_frame.pack(fill="x", padx=14, pady=(2, 16))
        self.nav_buttons = {}
        for key, title, sub in self.NAV_ITEMS:
            b = tk.Button(self.nav_frame, text=f"{title}\n{sub}", anchor="w", justify="left",
                          command=lambda k=key: self.show_page(k), bd=0, relief="flat", cursor="hand2",
                          bg=self.C["black"], fg=self.C["muted"], activebackground=self.C["panel"],
                          activeforeground=self.C["text"], font=("Segoe UI Semibold", 10), padx=18, pady=12)
            b.pack(fill="x", pady=3)
            self.nav_buttons[key] = b

        actions = tk.Frame(self.sidebar, bg=self.C["black"])
        actions.pack(fill="x", padx=18, pady=(4, 16))
        self.action_button(actions, "EXPORTAR INFORME", self.export_report, primary=True).pack(fill="x", pady=(0, 8))
        self.action_button(actions, "LIMPIAR SESIÓN", self.clear_dashboard).pack(fill="x")

        switches = self.panel(self.sidebar, bg="#0a0614", border="#28193f")
        switches.pack(fill="x", padx=18, pady=(0, 16))
        self.auto_var = tk.BooleanVar(value=True)
        cb = tk.Checkbutton(switches, text="Seguir resultados en vivo", variable=self.auto_var, command=lambda: setattr(self, "autoscroll", self.auto_var.get()),
                            bg="#0a0614", fg=self.C["soft"], selectcolor=self.C["panel"], activebackground="#0a0614", activeforeground="#fff",
                            bd=0, highlightthickness=0, font=("Segoe UI", 10), anchor="w")
        cb.pack(fill="x", padx=12, pady=(10, 4))
        cb2 = tk.Checkbutton(switches, text="Modo presentación F11", command=lambda: self.toggle_presentation(force=not self.presentation_mode),
                             bg="#0a0614", fg=self.C["soft"], selectcolor=self.C["panel"], activebackground="#0a0614", activeforeground="#fff",
                             bd=0, highlightthickness=0, font=("Segoe UI", 10), anchor="w")
        cb2.pack(fill="x", padx=12, pady=(4, 10))

        self.side_stats = self.label(self.sidebar, "0 eventos\n0 equipos\n0 evidencias", size=10, color=self.C["muted"], bg=self.C["black"], justify="left")
        self.side_stats.pack(side="bottom", anchor="w", padx=24, pady=22)

    def _build_header(self):
        header = tk.Frame(self.main, bg=self.C["bg2"])
        header.pack(fill="x", padx=24, pady=(20, 8))
        left = tk.Frame(header, bg=self.C["bg2"])
        left.pack(side="left", fill="x", expand=True)
        self.label(left, "ClickFish Panel Atacante", size=23, weight="black", color=self.C["text"], bg=self.C["bg2"]).pack(anchor="w")
        self.label(left, "Credenciales simuladas, archivos cifrados y eventos de la víctima en tiempo real", size=10, color=self.C["muted"], bg=self.C["bg2"]).pack(anchor="w", pady=(3, 0))
        right = tk.Frame(header, bg=self.C["bg2"])
        right.pack(side="right")
        self.clock_var = tk.StringVar(value=now_iso())
        self.label(right, textvariable=self.clock_var, size=10, color=self.C["muted"], bg=self.C["bg2"]).pack(anchor="e")
        self.action_button(right, "PRESENTAR", lambda: self.toggle_presentation(force=True)).pack(anchor="e", pady=(7, 0))
        self.after(1000, self._tick)

    def _tick(self):
        self.clock_var.set(now_iso())
        self.after(1000, self._tick)

    def _build_kpis(self):
        self.card_vars = {}
        kpis = tk.Frame(self.main, bg=self.C["bg2"])
        kpis.pack(fill="x", padx=24, pady=(8, 14))
        specs = [
            ("risk", "Impacto", "0", "exposición acumulada", self.C["red"]),
            ("creds", "Accesos visibles", "0", "posible entrada a servicios", self.C["orange"]),
            ("files", "Documentos", "0", "archivos visibles", self.C["cyan"]),
            ("hosts", "Equipos", "0", "puestos identificados", self.C["violet"]),
            ("critical", "Archivos afectados", "0", "bloqueo simulado", self.C["red"]),
        ]
        for i, spec in enumerate(specs):
            card = self.stat_card(kpis, *spec)
            card.pack(side="left", fill="both", expand=True, padx=(0, 12 if i < len(specs)-1 else 0))

    def _build_pages(self):
        self.page_host = tk.Frame(self.main, bg=self.C["bg2"])
        self.page_host.pack(fill="both", expand=True, padx=24, pady=(0, 20))
        self.pages = {}
        for key in ["executive", "evidence", "timeline", "assets", "tech"]:
            self.pages[key] = tk.Frame(self.page_host, bg=self.C["bg2"])

        self._build_executive_page(self.pages["executive"])
        self._build_evidence_page(self.pages["evidence"])
        self._build_timeline_page(self.pages["timeline"])
        self._build_assets_page(self.pages["assets"])
        self._build_tech_page(self.pages["tech"])

    def show_page(self, key):
        if not hasattr(self, "pages") or key not in self.pages:
            return
        self.current_page = key
        for p in self.pages.values():
            p.pack_forget()
        self.pages[key].pack(fill="both", expand=True)
        for k, b in self.nav_buttons.items():
            if k == key:
                b.configure(bg=self.C["panel2"], fg=self.C["text"], activebackground=self.C["panel2"])
            else:
                b.configure(bg=self.C["black"], fg=self.C["muted"], activebackground=self.C["panel"])

    # ---------- páginas ----------
    def _build_executive_page(self, parent):
        """Vista ejecutiva limpia: una pantalla, sin scroll ni cajas cortadas.

        Objetivo UX:
        - Que una persona no técnica entienda en 5 segundos qué ha pasado.
        - CAPTCHA falso como origen, consecuencias como centro.
        - Sin radar, sin señales SOC, sin exceso de texto.
        """
        parent.grid_columnconfigure(0, weight=1)
        parent.grid_rowconfigure(2, weight=1)

        # HERO: mensaje principal, corto y contundente
        hero = self.panel(parent, bg="#111c2e", border="#26364d")
        hero.grid(row=0, column=0, sticky="ew", pady=(0, 12))
        hero.grid_columnconfigure(0, weight=1)
        hero_body = tk.Frame(hero, bg="#111c2e")
        hero_body.grid(row=0, column=0, sticky="ew", padx=24, pady=16)
        top = tk.Frame(hero_body, bg="#111c2e")
        top.pack(fill="x")
        self.pill(top, "CAPTCHA FALSO", self.C["red"], fg="#ffffff").pack(side="left")
        self.pill(top, "DEMO AUTORIZADA", self.C["cyan"]).pack(side="left", padx=8)
        self.hero_big = tk.StringVar(value="Esperando ejecución del CAPTCHA")
        self.hero_small = tk.StringVar(value="Cuando llegue la demo, esta pantalla mostrará qué queda expuesto y por qué importa al negocio.")
        self.label(hero_body, textvariable=self.hero_big, size=23, weight="black", color=self.C["text"], bg="#111c2e", wraplength=1260, justify="left").pack(anchor="w", pady=(10, 2))
        self.label(hero_body, textvariable=self.hero_small, size=11, color=self.C["soft"], bg="#111c2e", wraplength=1260, justify="left").pack(anchor="w")

        # CADENA: compacta, no se corta y explica el origen real del problema
        chain_panel = self.panel(parent, bg=self.C["bg2"], border=self.C["stroke"])
        chain_panel.grid(row=1, column=0, sticky="ew", pady=(0, 12))
        self.chain_canvas = tk.Canvas(chain_panel, height=150, bg=self.C["bg2"], highlightthickness=0)
        self.chain_canvas.pack(fill="x", expand=False, padx=10, pady=8)

        # ZONA INFERIOR: consecuencias a la derecha, lectura ejecutiva a la izquierda
        body = tk.Frame(parent, bg=self.C["bg2"])
        body.grid(row=2, column=0, sticky="nsew")
        body.grid_columnconfigure(0, weight=3)
        body.grid_columnconfigure(1, weight=2)
        body.grid_rowconfigure(0, weight=1)

        brief_panel = self.panel(body, bg=self.C["glass"], border=self.C["stroke"])
        brief_panel.grid(row=0, column=0, sticky="nsew", padx=(0, 12))
        self.label(brief_panel, "LO QUE DEBE ENTENDER DIRECCIÓN", size=12, weight="bold", color=self.C["cyan"], bg=self.C["glass"]).pack(anchor="w", padx=20, pady=(18, 8))
        self.brief_canvas = tk.Canvas(brief_panel, bg=self.C["glass"], highlightthickness=0)
        self.brief_canvas.pack(fill="both", expand=True, padx=16, pady=(0, 16))

        risk_panel = self.panel(body, bg=self.C["glass"], border=self.C["stroke"])
        risk_panel.grid(row=0, column=1, sticky="nsew")
        self.label(risk_panel, "POR QUÉ ES PELIGROSO", size=12, weight="bold", color=self.C["cyan"], bg=self.C["glass"]).pack(anchor="w", padx=20, pady=(18, 4))
        self.label(risk_panel, "El cliente no necesita entender comandos: necesita ver qué información queda expuesta.", size=9, color=self.C["muted"], bg=self.C["glass"], wraplength=420, justify="left").pack(anchor="w", padx=20, pady=(0, 6))
        self.map_canvas = tk.Canvas(risk_panel, bg=self.C["glass"], highlightthickness=0)
        self.map_canvas.pack(fill="both", expand=True, padx=12, pady=(0, 14))

    def _bind_scrollwheel(self, canvas):
        """Permite bajar/subir con la rueda del ratón en páginas largas."""
        def _on_mousewheel(event):
            try:
                delta = int(-1 * (event.delta / 120)) if event.delta else 0
                canvas.yview_scroll(delta, "units")
            except Exception:
                pass
        canvas.bind("<Enter>", lambda e: canvas.bind_all("<MouseWheel>", _on_mousewheel))
        canvas.bind("<Leave>", lambda e: canvas.unbind_all("<MouseWheel>"))

    def _build_scroll_page(self, parent, title, subtitle):
        h = tk.Frame(parent, bg=self.C["bg2"])
        h.pack(fill="x", pady=(0, 12))
        self.label(h, title, size=20, weight="black", color=self.C["text"], bg=self.C["bg2"]).pack(anchor="w")
        self.label(h, subtitle, size=10, color=self.C["muted"], bg=self.C["bg2"]).pack(anchor="w", pady=(2, 0))
        body = self.panel(parent, bg=self.C["glass"], border=self.C["stroke"])
        body.pack(fill="both", expand=True)
        canvas = tk.Canvas(body, bg=self.C["glass"], highlightthickness=0)
        scroll = ttk.Scrollbar(body, orient="vertical", command=canvas.yview)
        inner = tk.Frame(canvas, bg=self.C["glass"])
        inner.bind("<Configure>", lambda e: canvas.configure(scrollregion=canvas.bbox("all")))
        window_id = canvas.create_window((0, 0), window=inner, anchor="nw")
        canvas.bind("<Configure>", lambda e, cid=window_id: canvas.itemconfigure(cid, width=e.width))
        canvas.configure(yscrollcommand=scroll.set)
        canvas.pack(side="left", fill="both", expand=True)
        scroll.pack(side="right", fill="y")
        self._bind_scrollwheel(canvas)
        return inner, canvas

    def _build_evidence_page(self, parent):
        self.evidence_inner, self.evidence_canvas = self._build_scroll_page(
            parent,
            "Resultados visibles para el cliente",
            "Resultados finales que entiende cualquier persona: accesos, documentos y posible impacto tipo ransomware."
        )

    def _build_timeline_page(self, parent):
        self.timeline_inner, self.timeline_canvas = self._build_scroll_page(
            parent,
            "Historia de la exposición",
            "Una cronología sencilla: qué hizo la persona y qué quedó expuesto después."
        )

    def _build_assets_page(self, parent):
        """Página pensada para concienciación: muestra el resultado final, no la técnica."""
        parent.grid_columnconfigure(0, weight=1)
        parent.grid_rowconfigure(1, weight=1)

        h = tk.Frame(parent, bg=self.C["bg2"])
        h.grid(row=0, column=0, sticky="ew", pady=(0, 12))
        self.label(h, "Credenciales y documentos expuestos", size=20, weight="black", color=self.C["text"], bg=self.C["bg2"]).pack(anchor="w")
        self.label(h, "Vista clara para cliente: usuarios, contraseñas y documentos, sin explicar comandos ni telemetría.", size=10, color=self.C["muted"], bg=self.C["bg2"]).pack(anchor="w", pady=(2, 0))

        body = self.panel(parent, bg=self.C["glass"], border=self.C["stroke"])
        body.grid(row=1, column=0, sticky="nsew")
        body.grid_rowconfigure(0, weight=1)
        body.grid_columnconfigure(0, weight=1)

        canvas = tk.Canvas(body, bg=self.C["glass"], highlightthickness=0)
        scroll = ttk.Scrollbar(body, orient="vertical", command=canvas.yview)
        inner = tk.Frame(canvas, bg=self.C["glass"])
        self.assets_inner = inner
        inner.bind("<Configure>", lambda e: canvas.configure(scrollregion=canvas.bbox("all")))
        self.assets_window = canvas.create_window((0, 0), window=inner, anchor="nw")
        canvas.configure(yscrollcommand=scroll.set)
        canvas.grid(row=0, column=0, sticky="nsew")
        scroll.grid(row=0, column=1, sticky="ns")
        self.assets_canvas = canvas
        canvas.bind("<Configure>", lambda e: canvas.itemconfigure(self.assets_window, width=e.width))
        self._bind_scrollwheel(canvas)

        self.assets_summary = tk.Frame(inner, bg=self.C["glass"])
        self.assets_summary.pack(fill="x", padx=16, pady=(16, 10))

        columns = tk.Frame(inner, bg=self.C["glass"])
        columns.pack(fill="both", expand=True, padx=16, pady=(0, 16))
        columns.grid_columnconfigure(0, weight=1)
        columns.grid_columnconfigure(1, weight=1)

        left = self.panel(columns, bg=self.C["panel"], border=self.C["stroke"])
        right = self.panel(columns, bg=self.C["panel"], border=self.C["stroke"])
        left.grid(row=0, column=0, sticky="nsew", padx=(0, 8))
        right.grid(row=0, column=1, sticky="nsew", padx=(8, 0))

        self.label(left, "CREDENCIALES VISIBLES", size=12, weight="bold", color=self.C["orange"], bg=self.C["panel"]).pack(anchor="w", padx=18, pady=(16, 4))
        self.label(left, "Usuarios y contraseñas mostradas en la simulación.", size=9, color=self.C["muted"], bg=self.C["panel"]).pack(anchor="w", padx=18, pady=(0, 8))
        self.label(right, "DOCUMENTOS Y ARCHIVOS", size=12, weight="bold", color=self.C["cyan"], bg=self.C["panel"]).pack(anchor="w", padx=18, pady=(16, 4))
        self.label(right, "Documentos localizados o afectados, presentados como activos de negocio.", size=9, color=self.C["muted"], bg=self.C["panel"]).pack(anchor="w", padx=18, pady=(0, 8))

        self.creds_box = tk.Frame(left, bg=self.C["panel"])
        self.creds_box.pack(fill="both", expand=True, padx=14, pady=(0, 14))
        self.docs_box = tk.Frame(right, bg=self.C["panel"])
        self.docs_box.pack(fill="both", expand=True, padx=14, pady=(0, 14))

    def _build_tech_page(self, parent):
        parent.grid_columnconfigure(0, weight=2)
        parent.grid_columnconfigure(1, weight=3)
        parent.grid_rowconfigure(1, weight=1)
        h = tk.Frame(parent, bg=self.C["bg2"])
        h.grid(row=0, column=0, columnspan=2, sticky="ew", pady=(0, 12))
        self.label(h, "Raw Technical View", size=20, weight="black", color=self.C["text"], bg=self.C["bg2"]).pack(anchor="w")
        self.label(h, "Solo para instructor: JSON recibido y resumen del evento seleccionado.", size=10, color=self.C["muted"], bg=self.C["bg2"]).pack(anchor="w")
        left = self.panel(parent, bg=self.C["glass"], border=self.C["stroke"])
        right = self.panel(parent, bg=self.C["glass"], border=self.C["stroke"])
        left.grid(row=1, column=0, sticky="nsew", padx=(0, 8))
        right.grid(row=1, column=1, sticky="nsew", padx=(8, 0))
        self.tech_list = tk.Frame(left, bg=self.C["glass"])
        self.tech_list.pack(fill="both", expand=True, padx=14, pady=14)
        self.detail_summary = tk.Text(right, height=8, bg=self.C["panel"], fg=self.C["soft"], relief="flat", wrap="word", font=("Segoe UI", 11), padx=14, pady=14)
        self.detail_summary.pack(fill="x", padx=14, pady=(14, 8))
        self.detail_json = tk.Text(right, bg=self.C["black"], fg="#d7f9ff", relief="flat", wrap="none", font=("Consolas", 10), padx=14, pady=14)
        self.detail_json.pack(fill="both", expand=True, padx=14, pady=(0,14))

    # ---------- render ----------
    def animate(self):
        self.pulse = (self.pulse + 1) % 100
        self.draw_status()
        self.draw_breach_map()
        self.draw_attack_chain()
        self.draw_brief()
        self.after(180, self.animate)

    def draw_status(self):
        c = self.status_canvas
        if not c.winfo_exists():
            return
        c.delete("all")
        w = max(c.winfo_width(), 240)
        c.create_rectangle(0, 0, w, 88, fill="#0b1220", outline="")
        c.create_oval(18, 38, 30, 50, fill=self.C["green"], outline="")
        c.create_text(46, 34, text="DEMO RECIBIENDO DATOS", anchor="w", fill=self.C["text"], font=("Segoe UI Semibold", 10))
        c.create_text(46, 54, text=f"sesión activa", anchor="w", fill=self.C["muted"], font=("Segoe UI", 9))
        # barra de actividad sobria
        for i in range(7):
            x = w - 72 + i*8
            h = 12 + ((i + self.pulse//4) % 4) * 5
            c.create_rectangle(x, 65-h, x+4, 65, fill=self.C["cyan"] if i % 2 else self.C["stroke2"], outline="")

    def draw_attack_chain(self):
        """Cadena visual compacta: se lee entera y no se corta en ventana normal."""
        c = getattr(self, "chain_canvas", None)
        if not c or not c.winfo_exists():
            return
        c.delete("all")
        w = max(c.winfo_width(), 900)
        h = max(c.winfo_height(), 150)
        c.create_rectangle(0, 0, w, h, fill=self.C["bg2"], outline="")

        steps = [
            ("1", "CAPTCHA falso", "La persona confía", bool(self.events), self.C["cyan"]),
            ("2", "Acción ejecutada", "La persona acepta", bool(self.events), self.C["cyan"]),
            ("3", "Identidad", "Usuario y equipo", bool(self.type_counter.get("system_info") or self.type_counter.get("user_context")), self.C["cyan"]),
            ("4", "Documentos", "Archivos visibles", bool(self.type_counter.get("file_metadata") or self.type_counter.get("files_encrypted")), self.C["orange"]),
            ("5", "Accesos", "Credenciales", bool(self.credentials), self.C["red"]),
            ("6", "Negocio", "Fraude / ransomware", bool(self.severity_counter["critical"] or self.severity_counter["high"]), self.C["red"]),
        ]

        margin = 44
        title_y = 18
        y = 72
        gap = (w - margin * 2) / max(1, (len(steps) - 1))
        c.create_text(margin, title_y, anchor="w", text="Cadena de exposición del CAPTCHA", fill=self.C["text"], font=("Segoe UI Semibold", 13))
        c.create_text(margin + 245, title_y, anchor="w", text="lo importante no es la ventana negra: es lo que queda visible después", fill=self.C["muted"], font=("Segoe UI", 9))

        for i, (num, title, subtitle, active, accent) in enumerate(steps):
            x = margin + i * gap
            if i > 0:
                prev_x = margin + (i - 1) * gap
                line_col = accent if active else self.C["stroke2"]
                c.create_line(prev_x + 22, y, x - 22, y, fill=line_col, width=2)
                c.create_polygon(x - 28, y - 5, x - 20, y, x - 28, y + 5, fill=line_col, outline="")

            fill = accent if active else "#1a2537"
            text_col = "#06111f" if active and accent != self.C["red"] else "#ffffff"
            c.create_oval(x - 24, y - 24, x + 24, y + 24, fill=fill, outline=accent if active else self.C["stroke"], width=1)
            c.create_text(x, y, text=num, fill=text_col, font=("Segoe UI Black", 13))
            c.create_text(x, y + 39, text=title, fill=self.C["text"], font=("Segoe UI Semibold", 8), width=110)
            c.create_text(x, y + 58, text=subtitle, fill=self.C["muted"], font=("Segoe UI", 7), width=112, justify="center")
    def draw_breach_map(self):
        """Resumen ejecutivo de consecuencias: sin IPs, sin DNS, sin jerga técnica."""
        c = getattr(self, "map_canvas", None)
        if not c or not c.winfo_exists():
            return
        c.delete("all")
        w = max(c.winfo_width(), 380)
        h = max(c.winfo_height(), 260)
        c.create_rectangle(0, 0, w, h, fill=self.C["glass"], outline="")

        visible_files = self.card_vars.get("files").get() if hasattr(self, "card_vars") else "0"
        items = [
            ("Quién", "Empleado y equipo identificados", bool(self.events), self.C["cyan"]),
            ("Contraseñas", f"{len(self.credentials)} usuarios/contraseñas", bool(self.credentials), self.C["orange"]),
            ("Documentos", f"{visible_files} documentos visibles", bool(int(visible_files) if str(visible_files).isdigit() else 0), self.C["cyan"]),
            ("Ransomware", f"{self.files_locked} archivos bloqueados en demo", bool(self.files_locked), self.C["red"]),
            ("Negocio", "fraude, suplantación o interrupción", bool(self.events), self.C["red"]),
        ]

        pad = 12
        row_h = max(42, (h - 42) // len(items))
        y = 8
        for title, desc, active, accent in items:
            fill = "#172235" if active else "#101827"
            outline = accent if active else self.C["stroke"]
            c.create_rectangle(pad, y, w - pad, y + row_h - 8, fill=fill, outline=outline, width=1)
            c.create_oval(pad + 13, y + 12, pad + 27, y + 26, fill=accent if active else self.C["stroke2"], outline="")
            c.create_text(pad + 40, y + 7, anchor="nw", text=title, fill=self.C["text"], font=("Segoe UI Semibold", 9), width=95)
            c.create_text(pad + 135, y + 7, anchor="nw", text=desc, fill=self.C["soft"] if active else self.C["muted"], font=("Segoe UI", 8), width=max(160, w - 160))
            y += row_h

        c.create_rectangle(pad, h - 32, w - pad, h - 5, fill="#111c2e", outline=self.C["stroke"])
        c.create_text(pad + 10, h - 18, anchor="w", text="Idea clave: el CAPTCHA era la puerta; el resultado son datos y accesos visibles.", fill=self.C["text"], font=("Segoe UI Semibold", 8), width=w - pad*2 - 20)

    def draw_brief(self):
        """Brief ejecutivo: resultados finales, no telemetría."""
        c = getattr(self, "brief_canvas", None)
        if not c or not c.winfo_exists():
            return
        c.delete("all")
        w = max(c.winfo_width(), 500)
        h = max(c.winfo_height(), 260)
        c.create_rectangle(0, 0, w, h, fill=self.C["glass"], outline="")

        if not self.events:
            title = "Un CAPTCHA falso puede parecer una verificación normal."
            body = "La demo mostrará lo que una persona no técnica sí entiende: contraseñas visibles, documentos localizados, archivos afectados y riesgo para la empresa."
            bullets = ["No se explican comandos.", "No se muestra jerga técnica en la vista de cliente.", "Se enseña el resultado final."]
        else:
            hosts = ", ".join(sorted(self.hosts.keys())) or "N/D"
            users = ", ".join(sorted({e.get("user", "") for e in self.events if e.get("user")})) or "N/D"
            visible_files = self.card_vars["files"].get()
            title = "Lo importante no es cómo ocurrió: es lo que ya quedó expuesto."
            body = "La persona confió en un CAPTCHA falso. Desde ese momento, la organización puede perder control sobre identidad, accesos, documentos y continuidad operativa."
            bullets = [
                f"Empleado y equipo: {users} / {hosts}",
                f"Credenciales o accesos visibles: {len(self.credentials)}",
                f"Documentos o archivos visibles: {visible_files}",
                f"Archivos bloqueados en la simulación: {self.files_locked}",
            ]

        c.create_text(10, 8, anchor="nw", text=title, fill=self.C["text"], font=("Segoe UI Semibold", 14), width=w - 20)
        c.create_text(10, 48, anchor="nw", text=body, fill=self.C["soft"], font=("Segoe UI", 11), width=w - 20)

        y = 116
        for b in bullets[:4]:
            c.create_oval(14, y + 5, 24, y + 15, fill=self.C["cyan"], outline="")
            c.create_text(36, y, anchor="nw", text=b, fill=self.C["text"], font=("Segoe UI", 11), width=w - 52)
            y += 34

        c.create_rectangle(10, h - 50, w - 10, h - 10, fill="#111c2e", outline=self.C["stroke"])
        c.create_text(24, h - 31, anchor="w", text="Mensaje para dirección: una acción rutinaria puede revelar activos críticos sin que el empleado lo entienda.", fill=self.C["soft"], font=("Segoe UI Semibold", 10), width=w - 48)

    def refresh_all(self):
        self.update_cards()
        self.render_executive()
        self.render_evidence()
        self.render_timeline()
        self.render_assets()
        self.render_tech_list()
        self.side_stats.config(text=f"{len(self.events)} eventos\n{len(self.hosts)} equipos\n{len(self.findings)} evidencias")

    def update_cards(self):
        risk = sum(RISK_POINTS.get(e.get("severity", "low"), 1) for e in self.events)
        metadata_files = 0
        for e in self.events:
            if e.get("type") == "file_metadata" and isinstance(e.get("data"), dict):
                metadata_files = max(metadata_files, int(e["data"].get("total_items", 0) or 0))
        self.card_vars["risk"].set(str(risk))
        self.card_vars["creds"].set(str(len(self.credentials)))
        self.card_vars["files"].set(str(max(self.files_locked, metadata_files, len(self.files))))
        self.card_vars["hosts"].set(str(len(self.hosts)))
        self.card_vars["critical"].set(str(self.severity_counter["critical"] + self.severity_counter["high"]))

    def render_executive(self):
        """Actualiza solo lo imprescindible de la vista ejecutiva: claro, simple y sin saturar."""
        if not self.events:
            self.hero_big.set("Esperando ejecución del CAPTCHA")
            self.hero_small.set("Cuando llegue la demo, se mostrará qué información corporativa queda visible y por qué supone un riesgo real.")
            self.draw_attack_chain(); self.draw_breach_map(); self.draw_brief()
            return

        hosts = ", ".join(sorted(self.hosts.keys())) or "N/D"
        users = ", ".join(sorted({e.get("user", "") for e in self.events if e.get("user")})) or "N/D"
        visible_files = self.card_vars["files"].get()
        high_alerts = self.card_vars["critical"].get()
        self.hero_big.set("El CAPTCHA falso ya ha mostrado resultados visibles")
        self.hero_small.set(
            f"En segundos se ha identificado a {users} en {hosts}. "
            f"También se han mostrado {len(self.credentials)} credenciales/accesos, {visible_files} documentos/archivos y {self.files_locked} archivos afectados en la simulación."
        )
        self.draw_attack_chain(); self.draw_breach_map(); self.draw_brief()

    def small_signal(self, parent, event):
        sev = event.get("severity", "low")
        accent = self.SEV_ACCENT.get(sev, self.C["cyan"])
        row = tk.Frame(parent, bg=self.C["panel"], highlightthickness=1, highlightbackground=self.C["stroke"])
        row.pack(fill="x", pady=5)
        tk.Frame(row, bg=accent, width=4).pack(side="left", fill="y")
        body = tk.Frame(row, bg=self.C["panel"])
        body.pack(side="left", fill="both", expand=True, padx=10, pady=8)
        self.label(body, event.get("label", event.get("type", "evento")), size=10, weight="bold", color=self.C["text"], bg=self.C["panel"]).pack(anchor="w")
        self.label(body, event.get("summary", ""), size=9, color=self.C["muted"], bg=self.C["panel"], wraplength=330, justify="left").pack(anchor="w")

    def business_impact_items(self):
        """Resultados finales para cliente: credenciales, documentos, ransomware e impacto humano."""
        hosts = ", ".join(sorted(self.hosts.keys())) or "Sin datos"
        users = ", ".join(sorted({e.get("user", "") for e in self.events if e.get("user")})) or "Sin datos"
        visible_files = self.card_vars.get("files").get() if hasattr(self, "card_vars") else "0"
        items = []

        if self.events:
            items.append({
                "title": "Empleado y equipo identificados",
                "value": f"{users} / {hosts}",
                "impact": "Permite personalizar engaños posteriores: correos falsos, llamadas, suplantación o presión directa al empleado.",
                "accent": self.C["cyan"],
                "level": "Visible"
            })
        if self.credentials:
            items.append({
                "title": f"{len(self.credentials)} usuarios o contraseñas visibles",
                "value": "Accesos de ejemplo mostrados de forma comprensible para cliente",
                "impact": "Una contraseña reutilizada puede abrir correo, VPN, Wi‑Fi, ERP o servicios internos. Esto es lo que entiende cualquier departamento.",
                "accent": self.C["orange"],
                "level": "Crítico"
            })
        try:
            file_count = int(str(visible_files).split()[0])
        except Exception:
            file_count = 0
        if file_count:
            items.append({
                "title": f"{visible_files} documentos o archivos visibles",
                "value": "Nombres de archivos, certificados, presupuestos, clientes o carpetas de trabajo",
                "impact": "Aunque no se lea el contenido, el nombre de un documento puede revelar clientes, proyectos, facturas, nóminas o información sensible.",
                "accent": self.C["cyan"],
                "level": "Alto"
            })
        if self.files_locked:
            items.append({
                "title": f"{self.files_locked} archivos afectados por ransomware simulado",
                "value": "Archivos renombrados o bloqueados dentro del entorno controlado",
                "impact": "Representa el impacto que dirección entiende al instante: documentos de trabajo que dejan de estar disponibles.",
                "accent": self.C["red"],
                "level": "Crítico"
            })
        if self.type_counter.get("screenshot_simulated") or self.type_counter.get("screen_capture_simulated"):
            items.append({
                "title": "Información visible en pantalla expuesta",
                "value": "Correos, chats, CRM, navegador o documentos abiertos",
                "impact": "No todo está en archivos: lo que una persona tiene abierto también puede revelar información de negocio.",
                "accent": self.C["orange"],
                "level": "Alto"
            })
        if self.events:
            items.append({
                "title": "Riesgo para negocio generado en segundos",
                "value": "Fraude, robo de cuentas, suplantación, presión al empleado o interrupción del trabajo",
                "impact": "El mensaje es sencillo: una verificación falsa puede acabar mostrando usuarios, contraseñas, documentos y riesgo real para el negocio.",
                "accent": self.C["red"],
                "level": "Relevante"
            })
        return items[:8]

    def impact_result_card(self, parent, item, index):
        card = tk.Frame(parent, bg=self.C["panel"], highlightthickness=1, highlightbackground=self.C["stroke"])
        card.grid(row=index//2, column=index%2, sticky="nsew", padx=12, pady=12)
        parent.grid_columnconfigure(0, weight=1)
        parent.grid_columnconfigure(1, weight=1)
        accent = item["accent"]
        tk.Frame(card, bg=accent, height=5).pack(fill="x")
        body = tk.Frame(card, bg=self.C["panel"])
        body.pack(fill="both", expand=True, padx=18, pady=16)
        top = tk.Frame(body, bg=self.C["panel"])
        top.pack(fill="x")
        self.label(top, "RESULTADO VISIBLE", size=8, weight="bold", color=accent, bg=self.C["panel"]).pack(side="left")
        self.pill(top, item["level"].upper(), accent, fg="#06111f", padx=9).pack(side="right")
        self.label(body, item["title"], size=16, weight="bold", color=self.C["text"], bg=self.C["panel"], wraplength=540, justify="left").pack(anchor="w", pady=(12, 6))
        self.label(body, item["value"], size=12, color=self.C["soft"], bg=self.C["panel"], wraplength=540, justify="left").pack(anchor="w")
        tk.Frame(body, bg=self.C["stroke"], height=1).pack(fill="x", pady=12)
        self.label(body, item["impact"], size=10, color=self.C["muted"], bg=self.C["panel"], wraplength=540, justify="left").pack(anchor="w")

    def simple_event_story(self, event):
        t = event.get("type", "")
        d = event.get("data", {}) if isinstance(event.get("data"), dict) else {}
        mapping = {
            "demo_start": ("La persona confía en el CAPTCHA", "Empieza la cadena de exposición."),
            "system_info": ("Se identifica el puesto", "La demo ya sabe desde qué equipo se ha ejecutado."),
            "user_context": ("Se identifica al empleado", "La acción queda asociada a una persona concreta."),
            "file_metadata": ("Se localizan documentos", f"Aparecen {d.get('total_items', 0)} nombres o rutas de trabajo."),
            "network": ("Se obtiene contexto de la empresa", "Aparecen señales que ayudan a personalizar el engaño o el fraude."),
            "processes": ("Se conocen hábitos de trabajo", "La demo muestra que también se puede saber qué usa la persona para trabajar."),
            "persistence_check": ("Riesgo de que el problema continúe", "El problema no siempre termina al cerrar la ventana."),
            "persistence_simulated": ("Se simula permanencia", "La demo muestra el riesgo de que el problema continúe."),
            "credentials_simulated": ("Usuarios y contraseñas visibles", "Aparecen accesos que cualquier persona entiende: usuario, servicio y contraseña."),
            "credentials_exposed": ("Usuarios y contraseñas visibles", "Aparecen accesos que cualquier persona entiende: usuario, servicio y contraseña."),
            "screenshot_simulated": ("Información abierta en pantalla", "Correos, chats o documentos visibles pueden acabar expuestos."),
            "screen_capture_simulated": ("Información abierta en pantalla", "Correos, chats o documentos visibles pueden acabar expuestos."),
            "network_discovery_simulated": ("Riesgo para más áreas", "Una primera víctima puede abrir camino a más impacto dentro de la organización."),
            "files_encrypted": ("Archivos bloqueados", f"Se muestra el impacto tipo ransomware sobre {d.get('count', 0)} archivos."),
            "ransom_note_created": ("Nota de impacto creada", "El usuario ve una consecuencia visible de la acción."),
            "ransomware_window_shown": ("Pantalla ransomware mostrada", "El impacto se vuelve evidente para cualquier persona."),
            "demo_complete": ("Demo finalizada", "La cadena de exposición queda completada."),
        }
        return mapping.get(t, (event.get("label", t), event.get("summary", "Evento recibido.")))

    def render_evidence(self):
        self.clear(self.evidence_inner)
        items = self.business_impact_items()
        if not items:
            self.empty_state(
                self.evidence_inner,
                "Aún no hay impacto visible",
                "Cuando se ejecute el CAPTCHA falso, esta pantalla mostrará resultados finales: credenciales, documentos, archivos afectados y riesgo de negocio."
            )
            return
        intro = tk.Frame(self.evidence_inner, bg=self.C["glass"])
        intro.grid(row=0, column=0, columnspan=2, sticky="ew", padx=12, pady=(12, 4))
        self.label(intro, "No hace falta entender comandos: estos son los resultados que ve el cliente.", size=13, weight="bold", color=self.C["text"], bg=self.C["glass"]).pack(anchor="w")
        self.label(intro, "La vista está pensada para concienciación: usuarios, contraseñas, documentos y consecuencias, no telemetría técnica.", size=10, color=self.C["muted"], bg=self.C["glass"]).pack(anchor="w", pady=(3, 0))
        for i, item in enumerate(items, start=2):
            self.impact_result_card(self.evidence_inner, item, i)
        if self.autoscroll:
            self.evidence_canvas.update_idletasks()
            self.evidence_canvas.yview_moveto(0.0)

    def evidence_card(self, parent, f, i):
        sev = f.get("severity", "low")
        accent = self.SEV_ACCENT.get(sev, self.C["cyan"])
        card = tk.Frame(parent, bg=self.C["panel"], highlightthickness=1, highlightbackground=self.C["stroke"])
        card.grid(row=i//2, column=i%2, sticky="nsew", padx=12, pady=12)
        parent.grid_columnconfigure(0, weight=1); parent.grid_columnconfigure(1, weight=1)
        tk.Frame(card, bg=accent, height=4).pack(fill="x")
        body = tk.Frame(card, bg=self.C["panel"])
        body.pack(fill="both", expand=True, padx=16, pady=14)
        top = tk.Frame(body, bg=self.C["panel"]); top.pack(fill="x")
        self.label(top, f.get("area", "EVIDENCIA").upper(), size=8, weight="bold", color=accent, bg=self.C["panel"]).pack(side="left")
        self.pill(top, SEV_ES.get(sev, sev.upper()), accent, fg="#08020f", padx=8).pack(side="right")
        self.label(body, f.get("title", ""), size=15, weight="bold", color=self.C["text"], bg=self.C["panel"], wraplength=520, justify="left").pack(anchor="w", pady=(10, 4))
        self.label(body, str(f.get("value", "")), size=11, color=self.C["soft"], bg=self.C["panel"], wraplength=530, justify="left").pack(anchor="w")
        self.label(body, f.get("impact", ""), size=10, color=self.C["muted"], bg=self.C["panel"], wraplength=530, justify="left").pack(anchor="w", pady=(8, 10))
        tk.Frame(body, bg=self.C["stroke"], height=1).pack(fill="x")
        self.label(body, f"{f.get('host','N/D')} · {f.get('user','N/D')} · {f.get('time','')}", size=8, color=self.C["muted2"], bg=self.C["panel"]).pack(anchor="w", pady=(8,0))

    def render_timeline(self):
        self.clear(self.timeline_inner)
        if not self.events:
            self.empty_state(self.timeline_inner, "Historia vacía", "Aquí se verá la secuencia en lenguaje sencillo cuando empiece la demo.")
            return
        header = tk.Frame(self.timeline_inner, bg=self.C["glass"])
        header.pack(fill="x", padx=18, pady=(16, 8))
        self.label(header, "Secuencia explicada sin jerga técnica", size=14, weight="bold", color=self.C["text"], bg=self.C["glass"]).pack(anchor="w")
        self.label(header, "Qué ocurrió después de confiar en el CAPTCHA falso.", size=10, color=self.C["muted"], bg=self.C["glass"]).pack(anchor="w", pady=(3,0))
        for idx, e in enumerate(self.events[-120:]):
            self.timeline_row(self.timeline_inner, e, idx)
        if self.autoscroll:
            self.timeline_canvas.update_idletasks()
            self.timeline_canvas.yview_moveto(1.0)

    def timeline_row(self, parent, e, idx):
        sev = e.get("severity", "low")
        accent = self.SEV_ACCENT.get(sev, self.C["cyan"])
        title, desc = self.simple_event_story(e)
        row = tk.Frame(parent, bg=self.C["glass"])
        row.pack(fill="x", padx=18, pady=6)
        dot = tk.Canvas(row, width=46, height=64, bg=self.C["glass"], highlightthickness=0)
        dot.pack(side="left")
        dot.create_line(23, 0, 23, 64, fill=self.C["stroke"], width=2)
        dot.create_oval(12, 22, 34, 44, fill=accent, outline="")
        box = tk.Frame(row, bg=self.C["panel"], highlightthickness=1, highlightbackground=self.C["stroke"])
        box.pack(side="left", fill="x", expand=True)
        box.bind("<Button-1>", lambda ev, event=e: self.select_event(event))
        body = tk.Frame(box, bg=self.C["panel"])
        body.pack(fill="x", padx=16, pady=11)
        self.label(body, f"{idx+1}. {title}", size=12, weight="bold", color=accent, bg=self.C["panel"]).pack(anchor="w")
        self.label(body, desc, size=10, color=self.C["soft"], bg=self.C["panel"], wraplength=1100, justify="left").pack(anchor="w", pady=(3, 0))
        self.label(body, f"{e.get('timestamp','')}", size=8, color=self.C["muted2"], bg=self.C["panel"]).pack(anchor="w", pady=(6,0))

    def render_assets(self):
        self.clear(self.assets_summary)
        self.clear(self.creds_box)
        self.clear(self.docs_box)

        summary_specs = [
            ("Credenciales", str(len(self.credentials)), "usuarios/contraseñas visibles", self.C["orange"]),
            ("Documentos", self.card_vars.get("files").get() if hasattr(self, "card_vars") else "0", "documentos visibles", self.C["cyan"]),
            ("Archivos bloqueados", str(self.files_locked), "impacto tipo ransomware", self.C["red"]),
        ]
        for i, (title, value, hint, accent) in enumerate(summary_specs):
            box = tk.Frame(self.assets_summary, bg=self.C["panel"], highlightthickness=1, highlightbackground=self.C["stroke"])
            box.pack(side="left", fill="x", expand=True, padx=(0, 10 if i < len(summary_specs)-1 else 0))
            tk.Frame(box, bg=accent, height=4).pack(fill="x")
            content = tk.Frame(box, bg=self.C["panel"])
            content.pack(fill="x", padx=16, pady=12)
            self.label(content, title.upper(), size=8, weight="bold", color=accent, bg=self.C["panel"]).pack(anchor="w")
            self.label(content, value, size=24, weight="black", color=self.C["text"], bg=self.C["panel"]).pack(anchor="w")
            self.label(content, hint, size=9, color=self.C["muted"], bg=self.C["panel"]).pack(anchor="w")

        if not self.credentials:
            self.empty_state(self.creds_box, "Sin credenciales todavía", "Aquí se mostrará el resultado final: usuario, contraseña o acceso visible.")
        else:
            for row in self.credentials[-120:]:
                source, service, username, password, risk = row
                self.asset_row(
                    self.creds_box,
                    title=f"{username}",
                    line1=f"Contraseña/acceso: {password}",
                    line2=f"Servicio: {service}",
                    risk="Riesgo: puede permitir entrada a correo, VPN, Wi‑Fi, ERP o servicios internos.",
                    accent=self.C["orange"],
                    badge="CREDENCIAL"
                )

        if not self.files:
            self.empty_state(self.docs_box, "Sin documentos todavía", "Aquí aparecerán documentos localizados o archivos afectados por la simulación.")
        else:
            for row in self.files[-160:]:
                original, status, size = row
                import os as _os
                display_name = _os.path.basename(str(original)) or str(original)
                affected = "bloqueado" if ".encrypted" in str(original).lower() or "copia cifrada" in str(size).lower() or ".locked" in str(status).lower() or ".locked" in str(original).lower() else "localizado"
                self.asset_row(
                    self.docs_box,
                    title=display_name,
                    line1=f"Estado: {affected.upper()}" if affected == "bloqueado" else f"Estado: {affected}",
                    line2=f"Detalle: {size}" if size else "Detalle: nombre/ruta visible",
                    risk="Riesgo: el documento puede revelar clientes, proyectos, certificados, presupuestos o información sensible.",
                    accent=self.C["red"] if affected == "bloqueado" else self.C["cyan"],
                    badge="CIFRADO" if affected == "bloqueado" else "ARCHIVO"
                )

        if hasattr(self, "assets_canvas"):
            self.assets_canvas.update_idletasks()
            self.assets_canvas.yview_moveto(0.0)

    def asset_row(self, parent, title, line1, line2, risk, accent, badge="DATO"):
        card = tk.Frame(parent, bg=self.C["glass"], highlightthickness=1, highlightbackground=accent if badge in ("CREDENCIAL", "CIFRADO") else self.C["stroke"])
        card.pack(fill="x", pady=8)
        tk.Frame(card, bg=accent, width=6).pack(side="left", fill="y")
        body = tk.Frame(card, bg=self.C["glass"])
        body.pack(side="left", fill="both", expand=True, padx=16, pady=13)
        top = tk.Frame(body, bg=self.C["glass"])
        top.pack(fill="x")
        self.label(top, badge, size=9, weight="bold", color=accent, bg=self.C["glass"]).pack(side="left")
        self.label(body, str(title), size=13, weight="bold", color=self.C["text"], bg=self.C["glass"], wraplength=760, justify="left").pack(anchor="w", pady=(8, 3))
        if badge == "CREDENCIAL":
            self.label(body, str(line1), size=13, weight="bold", color=self.C["orange"], bg=self.C["glass"], wraplength=760, justify="left").pack(anchor="w")
        elif badge == "CIFRADO":
            self.label(body, str(line1), size=12, weight="bold", color=self.C["red"], bg=self.C["glass"], wraplength=760, justify="left").pack(anchor="w")
        else:
            self.label(body, str(line1), size=10, color=self.C["soft"], bg=self.C["glass"], wraplength=760, justify="left").pack(anchor="w")
        self.label(body, str(line2), size=10, color=self.C["soft"], bg=self.C["glass"], wraplength=760, justify="left").pack(anchor="w", pady=(3,0))
        self.label(body, str(risk), size=9, color=self.C["muted"], bg=self.C["glass"], wraplength=760, justify="left").pack(anchor="w", pady=(8,0))

    def render_tech_list(self):
        self.clear(self.tech_list)
        if not self.events:
            self.empty_state(self.tech_list, "Sin eventos técnicos", "Selecciona eventos del timeline cuando existan.")
            return
        for e in self.events[-80:][::-1]:
            b = tk.Button(self.tech_list, text=f"{e.get('timestamp','')} | {e.get('type','')} | {e.get('host','')}", anchor="w",
                          command=lambda event=e: self.select_event(event), bg=self.C["panel"], fg=self.C["soft"],
                          activebackground=self.C["panel3"], activeforeground="#fff", bd=0, relief="flat", padx=10, pady=8,
                          font=("Consolas", 9))
            b.pack(fill="x", pady=2)

    def empty_state(self, parent, title, subtitle):
        box = tk.Frame(parent, bg=parent.cget("bg"))
        box.pack(fill="x", padx=20, pady=24)
        self.label(box, title, size=14, weight="bold", color=self.C["text"], bg=parent.cget("bg")).pack(anchor="w")
        self.label(box, subtitle, size=10, color=self.C["muted"], bg=parent.cget("bg"), wraplength=700, justify="left").pack(anchor="w", pady=(4,0))

    # ---------- datos ----------
    def poll_events(self):
        changed = False
        while True:
            try:
                event = self.server.event_queue.get_nowait()
            except queue.Empty:
                break
            if "internal_error" in event:
                continue
            self.add_event(event)
            changed = True
        if changed:
            self.refresh_all()
        self.after(180, self.poll_events)

    def add_event(self, event):
        self.events.append(event)
        sev = event.get("severity", "low")
        self.type_counter[event.get("type", "unknown")] += 1
        self.severity_counter[sev] += 1
        host = event.get("host", "unknown")
        h = self.hosts[host]
        h["events"] += 1
        h["risk"] += RISK_POINTS.get(sev, 1)
        h["last"] = event.get("timestamp", "")
        h["user"] = event.get("user", "")
        h["types"][event.get("type", "unknown")] += 1
        if event.get("type") in ("credentials_exposed", "credentials_simulated"):
            self.ingest_credentials(event)
        if event.get("type") in ("files_encrypted", "file_metadata"):
            self.ingest_files(event)
        for finding in event_findings(event):
            self.findings.append(finding)

    def ingest_credentials(self, event):
        d = event.get("data", {}) if isinstance(event.get("data"), dict) else {}
        for c in d.get("credentials") or d.get("examples") or []:
            if not isinstance(c, dict):
                continue
            row = (
                c.get("source", "Acceso"),
                c.get("url") or c.get("service") or c.get("target") or c.get("status") or "N/D",
                c.get("username") or c.get("user") or event.get("user", "usuario"),
                c.get("password") or c.get("secret") or "SIMULADO",
                c.get("risk") or "Riesgo de acceso no autorizado a servicios internos",
            )
            if row not in self.credentials:
                self.credentials.append(row)

    def ingest_files(self, event):
        d = event.get("data", {}) if isinstance(event.get("data"), dict) else {}
        if event.get("type") == "files_encrypted":
            self.files_locked = max(self.files_locked, int(d.get("count", 0) or 0))
            for f in as_list(d.get("files"))[:500]:
                if isinstance(f, dict):
                    row = (os.path.basename(f.get("encrypted") or f.get("original", "Documento")), f"Original: {f.get('original', '')}", f"Copia cifrada: {f.get('encrypted', '')} · Tamaño: {f.get('size', '')}")
                    if row not in self.files:
                        self.files.append(row)
        elif event.get("type") == "file_metadata":
            for f in as_list(d.get("files"))[:500]:
                if isinstance(f, dict):
                    row = (f.get("name", "Documento"), f.get("folder", ""), f"{f.get('size_kb','')} KB · {f.get('modified','N/D')}")
                    if row not in self.files:
                        self.files.append(row)

    def select_event(self, event):
        self.selected_event = event
        self.detail_summary.delete("1.0", "end")
        self.detail_summary.insert("end",
            f"Tipo técnico: {event.get('type','')}\n"
            f"Nombre visible: {event.get('label', event.get('type',''))}\n"
            f"Impacto: {SEV_ES.get(event.get('severity',''), event.get('severity','').upper())}\n"
            f"Equipo/usuario: {event.get('host','')} / {event.get('user','')}\n\n"
            f"Qué significa:\n{event.get('impact','')}\n\n"
            f"Resultado:\n{event.get('summary','')}"
        )
        self.detail_json.delete("1.0", "end")
        self.detail_json.insert("end", json.dumps(event.get("data", {}), indent=2, ensure_ascii=False))
        self.show_page("tech")

    def clear_dashboard(self):
        self.events.clear(); self.findings.clear(); self.hosts.clear()
        self.type_counter.clear(); self.severity_counter.clear(); self.credentials.clear(); self.files.clear()
        self.files_locked = 0
        self.detail_summary.delete("1.0", "end")
        self.detail_json.delete("1.0", "end")
        self.refresh_all()

    def export_report(self):
        if not self.events:
            messagebox.showinfo("Exportar", "No hay eventos para exportar.")
            return
        path = filedialog.asksaveasfilename(
            title="Guardar informe",
            defaultextension=".json",
            initialdir=os.path.abspath(REPORT_DIR),
            filetypes=[("JSON", "*.json"), ("CSV", "*.csv")]
        )
        if not path:
            return
        if path.lower().endswith(".csv"):
            with open(path, "w", newline="", encoding="utf-8") as f:
                writer = csv.DictWriter(f, fieldnames=["timestamp", "severity", "host", "user", "type", "summary"])
                writer.writeheader()
                for e in self.events:
                    writer.writerow({k: e.get(k, "") for k in ["timestamp", "severity", "host", "user", "type", "summary"]})
        else:
            with open(path, "w", encoding="utf-8") as f:
                json.dump({
                    "generated_at": now_iso(),
                    "executive_summary": {
                        "risk": sum(RISK_POINTS.get(e.get("severity", "low"), 1) for e in self.events),
                        "credentials": len(self.credentials),
                        "files": self.card_vars["files"].get(),
                        "hosts": len(self.hosts),
                        "high_alerts": self.severity_counter["critical"] + self.severity_counter["high"],
                    },
                    "clear_findings": self.findings,
                    "credentials_view": self.credentials,
                    "events": self.events,
                }, f, indent=2, ensure_ascii=False)
        messagebox.showinfo("Exportar", f"Informe guardado:\n{path}")

    def toggle_presentation(self, force=None):
        enabled = (not self.presentation_mode) if force is None else bool(force)
        self.presentation_mode = enabled
        if enabled:
            self._normal_geometry = self.geometry()
            try:
                self.state("zoomed")
            except tk.TclError:
                self.attributes("-zoomed", True)
            if self._sidebar_visible:
                self.sidebar.pack_forget()
                self._sidebar_visible = False
            self.show_page("executive")
        else:
            if not self._sidebar_visible:
                self.sidebar.pack(side="left", fill="y", before=self.main)
                self._sidebar_visible = True
            try:
                self.state("normal")
            except tk.TclError:
                self.attributes("-zoomed", False)
            if self._normal_geometry:
                self.geometry(self._normal_geometry)

    def on_close(self):
        self.server.stop()
        self.destroy()


def main():
    """Permite abrir el panel directamente: python exfil_server.py --host 0.0.0.0 --port 4444"""
    import argparse
    parser = argparse.ArgumentParser(description="ClickFish Lab Dashboard")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", default=4444, type=int)
    args = parser.parse_args()
    app = Dashboard(ExfilServer(args.host, args.port))
    app.mainloop()


if __name__ == "__main__":
    main()
