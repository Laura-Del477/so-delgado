#!/usr/bin/env python3
"""Página de estado del servidor.

Solo usa la biblioteca estándar y lee /proc y statvfs: no necesita root ni
escribir en disco, por eso puede correr con ProtectSystem=strict y sin
capabilities (ver config/systemd/estado.service).
"""
import html
import os
import socket
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PUERTO = int(os.environ.get("ESTADO_PUERTO", "8080"))
DIRECCION = os.environ.get("ESTADO_DIRECCION", "0.0.0.0")
DISCOS = os.environ.get("ESTADO_DISCOS", "/ /srv/proyecto /srv/respaldos").split()


def leer(ruta, defecto="?"):
    try:
        with open(ruta, encoding="utf-8") as f:
            return f.read()
    except OSError:
        return defecto


def tiempo_encendido():
    seg = int(float(leer("/proc/uptime", "0").split()[0]))
    d, seg = divmod(seg, 86400)
    h, seg = divmod(seg, 3600)
    return f"{d} d {h} h {seg // 60} min"


def memoria():
    info = {}
    for linea in leer("/proc/meminfo", "").splitlines():
        clave, _, valor = linea.partition(":")
        info[clave] = int(valor.split()[0]) if valor.split() else 0
    total = info.get("MemTotal", 0) // 1024
    libre = info.get("MemAvailable", 0) // 1024
    return total, total - libre


def disco(ruta):
    try:
        st = os.statvfs(ruta)
    except OSError:
        return None
    total = st.f_blocks * st.f_frsize
    usado = total - st.f_bavail * st.f_frsize
    return total // 2**20, usado // 2**20


def pagina():
    total, usada = memoria()
    carga = " ".join(leer("/proc/loadavg", "? ? ?").split()[:3])
    filas = []
    for ruta in DISCOS:
        d = disco(ruta)
        if d and d[0]:
            filas.append(
                f"<tr><td>{html.escape(ruta)}</td><td>{d[1]} / {d[0]} MiB</td>"
                f"<td>{100 * d[1] // d[0]} %</td></tr>"
            )
    return f"""<!doctype html>
<html lang="es"><head><meta charset="utf-8"><title>Estado de {html.escape(socket.gethostname())}</title>
<meta http-equiv="refresh" content="10">
<style>body{{font-family:sans-serif;max-width:40em;margin:2em auto}}td{{padding:.2em 1em}}</style>
</head><body>
<h1>Estado de {html.escape(socket.gethostname())}</h1>
<p>Hora: {time.strftime("%Y-%m-%d %H:%M:%S")} &middot; Encendido: {tiempo_encendido()}</p>
<p>Carga (1, 5, 15 min): {carga} &middot; CPUs: {os.cpu_count()}</p>
<p>Memoria: {usada} / {total} MiB</p>
<table><tr><th>Disco</th><th>Usado</th><th></th></tr>{''.join(filas)}</table>
<p><small>Servicio <code>estado</code> &middot; PID {os.getpid()} &middot; UID {os.getuid()}</small></p>
</body></html>
"""


class Manejador(BaseHTTPRequestHandler):
    server_version = "estado/1.0"

    def do_GET(self):
        if self.path == "/salud":
            cuerpo, tipo = b"ok\n", "text/plain"
        elif self.path in ("/", "/index.html"):
            cuerpo, tipo = pagina().encode(), "text/html; charset=utf-8"
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", tipo)
        self.send_header("Content-Length", str(len(cuerpo)))
        self.end_headers()
        self.wfile.write(cuerpo)


if __name__ == "__main__":
    servidor = ThreadingHTTPServer((DIRECCION, PUERTO), Manejador)
    servidor.daemon_threads = True
    print(f"estado escuchando en {DIRECCION}:{PUERTO}", flush=True)
    servidor.serve_forever()
