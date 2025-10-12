#!/usr/bin/env python3
"""
Minimal PkgHive node server (refactored):
- Serves /manifest by reading JSON "binaries" from /var/cache/pkghive/
- Advertises via mDNS as _pkghive._tcp.local.
- Assumes /var/cache/pkghive exists and is world-writable (per assignment).
"""

import json
import os
import socket
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from zeroconf import Zeroconf, ServiceInfo

SERVICE_TYPE = "_pkghive._tcp.local."
PKG_DIR = "/var/cache/pkghive"  # per your instruction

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

# ------------------- package loader -------------------

def load_pkg_manifests(pkg_dir=PKG_DIR):
    """
    Reads all *.json files from pkg_dir and parses them.
    Returns:
      (packages, manifests)
      packages: dict name -> version_or_summary (string or None)
      manifests: dict name -> parsed_json
    """
    packages = {}
    manifests = {}
    try:
        files = [f for f in os.listdir(pkg_dir) if f.endswith(".json")]
    except FileNotFoundError:
        # Per your instruction the dir exists; but handle gracefully for local testing
        files = []

    for fname in files:
        path = os.path.join(pkg_dir, fname)
        name = fname[:-5]  # strip .json
        parsed = None
        try:
            with open(path, "r", encoding="utf-8") as fh:
                parsed = json.load(fh)
        except Exception as e:
            # If not valid JSON, skip but record error
            manifests[name] = {"_error": f"failed to parse json: {e}"}
            packages[name] = None
            continue

        manifests[name] = parsed

        # Heuristics to extract a version string for quick summary
        version = None
        if isinstance(parsed, dict):
            # common form: {"version": "1.0", ...}
            if "version" in parsed and isinstance(parsed["version"], (str, int, float)):
                version = str(parsed["version"])
            # alternate: {"pkgname": "1.0"} single-kv
            elif len(parsed) == 1:
                # pick the single value if it's a primitive
                single_val = next(iter(parsed.values()))
                if isinstance(single_val, (str, int, float)):
                    version = str(single_val)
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
            body = {
                **node_info,
                "packages": packages,
                "manifests": manifests
            }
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
        return  # suppress default request logging

def start_http_server(node_name, ip, port):
    server = HTTPServer((ip, port), ManifestHandler)
    server.node_name = node_name
    server.node_ip = ip
    print(f"[HTTP] Serving manifest for '{node_name}' at http://{ip}:{port}/manifest")
    t = threading.Thread(target=server.serve_forever, daemon=True)
    t.start()
    return server

# ------------------- MDNS -------------------

def advertise_service(node_name, ip, port):
    """
    Advertise the service and include a small TXT record listing package names.
    We intentionally only include package names to avoid hitting TXT size limits.
    """
    zeroconf = Zeroconf()
    packages, _ = load_pkg_manifests()
    pkgnames = list(packages.keys())
    # build description properties; encode as utf-8 bytes for zeroconf
    desc = {
        "node": node_name,
        "pkgs": json.dumps(pkgnames),  # small JSON list of names
    }
    info = ServiceInfo(
        SERVICE_TYPE,
        f"{node_name}.{SERVICE_TYPE}",
        addresses=[socket.inet_aton(ip)],
        port=port,
        properties={k: v.encode("utf-8") for k, v in desc.items()},
    )
    zeroconf.register_service(info)
    print(f"[mDNS] Registered service '{node_name}' ({ip}:{port}) as {SERVICE_TYPE} (advertised pkgs: {pkgnames})")
    return zeroconf, info

# ------------------- MAIN -------------------

def main():
    if len(sys.argv) < 3:
        print("Usage: python src/pkghive_node_server.py <node_name> <port>")
        sys.exit(1)

    node_name = sys.argv[1]
    port = int(sys.argv[2])
    ip = get_local_ip()

    http_server = start_http_server(node_name, ip, port)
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
