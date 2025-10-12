#!/usr/bin/env python3
"""
Minimal PkgHive node server (refactored):
- Serves /manifest by reading JSON "binaries" from /var/cache/pkghive/
- Advertises via mDNS as _pkghive._tcp.local.
- Node name and port can now be passed as optional CLI args, otherwise auto-generated.
"""

import json
import os
import socket
import sys
import threading
import time
import random
from http.server import BaseHTTPRequestHandler, HTTPServer
from zeroconf import Zeroconf, ServiceInfo

SERVICE_TYPE = "_pkghive._tcp.local."
PKG_DIR = "/var/cache/pkghive"
DEFAULT_PORT = 5000

# ------------------- utils -------------------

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

def generate_unique_node_name():
    hostname = socket.gethostname()
    mac = None
    # Try to get first non-loopback MAC
    try:
        import netifaces
        for iface in netifaces.interfaces():
            addrs = netifaces.ifaddresses(iface)
            if netifaces.AF_LINK in addrs:
                mac = addrs[netifaces.AF_LINK][0]["addr"]
                if mac and mac != "00:00:00:00:00:00":
                    break
    except ImportError:
        # netifaces not installed; fallback
        pass
    if mac:
        return f"{hostname}.{mac.replace(':','')}"
    else:
        rand = f"{random.randint(0,65535):04x}"
        return f"{hostname}.{rand}"

def find_next_free_port(start_port=DEFAULT_PORT):
    import socket
    port = start_port
    while True:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            try:
                s.bind(("", port))
                return port
            except OSError:
                port += 1

# ------------------- package loader -------------------

def load_pkg_manifests(pkg_dir=PKG_DIR):
    packages = {}
    manifests = {}
    try:
        files = [f for f in os.listdir(pkg_dir) if f.endswith(".json")]
    except FileNotFoundError:
        files = []

    for fname in files:
        path = os.path.join(pkg_dir, fname)
        name = fname[:-5]  # strip .json
        parsed = None
        try:
            with open(path, "r", encoding="utf-8") as fh:
                parsed = json.load(fh)
        except Exception as e:
            manifests[name] = {"_error": f"failed to parse json: {e}"}
            packages[name] = None
            continue
        manifests[name] = parsed

        # simple heuristics for version summary
        version = None
        if isinstance(parsed, dict):
            if "version" in parsed:
                version = str(parsed["version"])
            elif len(parsed) == 1:
                val = next(iter(parsed.values()))
                if isinstance(val, (str, int, float)):
                    version = str(val)
        elif isinstance(parsed, (str, int, float)):
            version = str(parsed)
        packages[name] = version

    return packages, manifests

# ------------------- HTTP -------------------

class ManifestHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/manifest":
            packages, manifests = load_pkg_manifests()
            node_info = {
                "node": self.server.node_name,
                "ip": self.server.node_ip,
                "port": self.server.server_port,
            }
            body = {**node_info, "packages": packages, "manifests": manifests}
            data = json.dumps(body, indent=2)
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data.encode("utf-8"))))
            self.end_headers()
            self.wfile.write(data.encode("utf-8"))
        else:
            self.send_response(404)
            self.end_headers()
            self.wfile.write(b"Not Found")

    def log_message(self, format, *args):
        return

def start_http_server(node_name, ip, port):
    """Try to bind the HTTP server; if port is in use, increment until free."""
    while True:
        try:
            server = HTTPServer((ip, port), ManifestHandler)
            break
        except OSError as e:
            if e.errno == 98:  # Address already in use
                print(f"[HTTP] Port {port} in use, trying next port...")
                port += 1
            else:
                raise
    server.node_name = node_name
    server.node_ip = ip
    print(f"[HTTP] Serving manifest for '{node_name}' at http://{ip}:{port}/manifest")
    t = threading.Thread(target=server.serve_forever, daemon=True)
    t.start()
    return server, port


# ------------------- MDNS -------------------

def advertise_service(node_name, ip, port):
    zeroconf = Zeroconf()
    packages, _ = load_pkg_manifests()
    pkgnames = list(packages.keys())
    desc = {
        "node": node_name,
        "pkgs": json.dumps(pkgnames)
    }
    info = ServiceInfo(
        SERVICE_TYPE,
        f"{node_name}.{SERVICE_TYPE}",
        addresses=[socket.inet_aton(ip)],
        port=port,
        properties={k: v.encode("utf-8") for k, v in desc.items()},
    )
    zeroconf.register_service(info)
    print(f"[mDNS] Registered service '{node_name}' ({ip}:{port}) as {SERVICE_TYPE} (pkgs: {pkgnames})")
    return zeroconf, info

# ------------------- MAIN -------------------
def main():
    import argparse
    parser = argparse.ArgumentParser(description="PkgHive Node Server")
    parser.add_argument("--node-name", type=str, help="Unique node name (default auto-generated)")
    parser.add_argument("--port", type=int, help="HTTP port (default next available ≥5000)")
    args = parser.parse_args()

    node_name = args.node_name if args.node_name else generate_unique_node_name()
    port = args.port if args.port else DEFAULT_PORT
    ip = get_local_ip()

    # Start server and automatically handle port conflicts
    http_server, port = start_http_server(node_name, ip, port)

    # Advertise using the port that was successfully bound
    zeroconf, info = advertise_service(node_name, ip, port)

    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        print("\nShutting down...")
    finally:
        http_server.shutdown()
        zeroconf.unregister_service(info)
        zeroconf.close()
        print("Node stopped cleanly.")

if __name__ == "__main__":
    main()
