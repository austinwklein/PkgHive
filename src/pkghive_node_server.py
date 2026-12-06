#!/usr/bin/env python3
"""
PkgHive Node Server
-------------------
- Serves /manifest by reading JSON data from /var/cache/pkghive/
- Advertises via mDNS as _pkghive._tcp.local.
- Runs until interrupted; shuts down cleanly.
"""

import json
import os
import socket
import sys
import threading
import time
import signal
import shutil
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from zeroconf import Zeroconf, ServiceInfo

import pkghive_cache
import pkghive_config

SERVICE_TYPE = "_pkghive._tcp.local."
PKG_DIR = "/var/cache/pkghive"
DEFAULT_PORT = 5000


# ------------------- Utilities -------------------

def get_local_ip():
    """Get LAN IP, fallback to loopback."""
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return "127.0.0.1"


def get_local_hostname():
    try:
        hostname = socket.gethostname()
        return hostname
    except socket.error as e:
        print(f"Error getting hostname: {e}")
        return None

def load_manifests():
    """Load manifest JSON files from PKG_DIR."""
    manifests = {}
    packages = {}
    if not os.path.exists(PKG_DIR):
        os.makedirs(PKG_DIR, exist_ok=True)

    for fn in os.listdir(PKG_DIR):
        if not fn.endswith(".json"):
            continue
        full_path = os.path.join(PKG_DIR, fn)
        try:
            with open(full_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            manifests[fn[:-5]] = data
            version = data.get("version") if isinstance(data, dict) else str(data)
            packages[fn[:-5]] = version or "unknown"
        except Exception as e:
            packages[fn[:-5]] = f"Error: {e}"
    return packages, manifests


# ------------------- HTTP Server -------------------

class ManifestHandler(BaseHTTPRequestHandler):
    def _blob(self, send_body):
        """HEAD/GET /blob/<sha256>: serve an RPM from the dnf cache by hash."""
        path = pkghive_cache.lookup(self.path[len("/blob/"):])
        if not path:
            self.send_response(404)
            self.end_headers()
            return
        try:
            size = os.path.getsize(path)
            f = open(path, "rb") if send_body else None
        except OSError:
            self.send_response(404)
            self.end_headers()
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/x-rpm")
        self.send_header("Content-Length", str(size))
        self.end_headers()
        if f:
            with f:
                shutil.copyfileobj(f, self.wfile, 1024 * 1024)

    def do_HEAD(self):
        if self.path.startswith("/blob/"):
            self._blob(send_body=False)
        else:
            self.send_response(404)
            self.end_headers()

    def do_GET(self):
        if self.path.startswith("/blob/"):
            self._blob(send_body=True)
        elif self.path == "/manifest":
            packages, manifests = load_manifests()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"packages": packages, "manifests": manifests}).encode())
        else:
            self.send_response(404)
            self.end_headers()

    def log_message(self, format, *args):
        # Suppress default HTTP logging output
        return


def start_http_server(ip, port):
    """Start the HTTP server (auto-increment port if in use)."""
    while True:
        try:
            server = ThreadingHTTPServer((ip, port), ManifestHandler)
            break
        except OSError as e:
            if e.errno == 98:  # Address already in use
                print(f"[HTTP] Port {port} in use, trying next one...")
                port += 1
            else:
                raise

    def serve():
        server.serve_forever()

    thread = threading.Thread(target=serve, daemon=True)
    thread.start()
    print(f"[HTTP] Serving manifest at http://{ip}:{port}/manifest")
    return server, port


# ------------------- mDNS Advertise -------------------

def advertise_service(node_name, ip, port):
    zeroconf = Zeroconf()
    info = ServiceInfo(
        SERVICE_TYPE,
        f"{node_name}.{SERVICE_TYPE}",
        addresses=[socket.inet_aton(ip)],
        port=port,
        properties={"description": "PkgHive Node"},
    )
    zeroconf.register_service(info)
    print(f"[mDNS] Advertised node '{node_name}' at {ip}:{port}")
    return zeroconf, info


# ------------------- Main -------------------

def main():
    ip = get_local_ip()
    port = pkghive_config.get("sharing", "port")
    host = get_local_hostname()

    http_server, actual_port = start_http_server(ip, port)
    node_name = f"pkghive-node-{host}-{int(time.time() % 1000)}"  # The time portion is used to make the name unique
    print(f"PKGHIVE_NODE_STARTED::{node_name}::{ip}:{actual_port}", flush=True)

    zeroconf, info = advertise_service(node_name, ip, actual_port)

    # Graceful shutdown
    def shutdown(signum, frame):
        print("\n[System] Shutting down node...")
        http_server.shutdown()
        zeroconf.unregister_service(info)
        zeroconf.close()
        print("[System] Node stopped cleanly.")
        sys.exit(0)

    signal.signal(signal.SIGINT, shutdown)
    signal.signal(signal.SIGTERM, shutdown)

    # Keep process alive indefinitely
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        shutdown(None, None)


if __name__ == "__main__":
    main()