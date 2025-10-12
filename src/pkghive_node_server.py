#!/usr/bin/env python3
# pkghive_node_server.py
# Usage: python src/pkghive_node_server.py <node_name> <port>
# Example: python src/pkghive_node_server.py nodeA 8080

import json
import socket
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from zeroconf import Zeroconf, ServiceInfo

def get_local_ip():
    """Try to get a usable LAN IP address."""
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return "127.0.0.1"


# ------------------- HTTP SERVER -------------------

class ManifestHandler(BaseHTTPRequestHandler):
    """Simple handler that returns a manifest JSON for GET /manifest"""

    # Static manifest for this demo
    MANIFEST = {
        "packages": {
            "openssl": "1.1.1k",
            "curl": "8.4.0",
            "nginx": "1.25.3"
        }
    }

    def do_GET(self):
        if self.path == "/manifest":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            node_info = {
                "node": self.server.node_name,
                "ip": self.server.node_ip,
                "port": self.server.server_port,
            }
            body = json.dumps({**node_info, **self.MANIFEST}, indent=2)
            self.wfile.write(body.encode("utf-8"))
        else:
            self.send_response(404)
            self.end_headers()
            self.wfile.write(b"Not Found")

    def log_message(self, format, *args):
        """Suppress noisy default logging."""
        return


def start_http_server(node_name, ip, port):
    server = HTTPServer((ip, port), ManifestHandler)
    server.node_name = node_name
    server.node_ip = ip
    print(f"[HTTP] Serving manifest for '{node_name}' at http://{ip}:{port}/manifest")
    t = threading.Thread(target=server.serve_forever, daemon=True)
    t.start()
    return server


# ------------------- MDNS ADVERTISER -------------------

def advertise_service(node_name, ip, port):
    zeroconf = Zeroconf()
    desc = {
        "node": node_name,
        "note": "pkghive node w/ manifest"
    }
    info = ServiceInfo(
        "_pkghive._tcp.local.",
        f"{node_name}._pkghive._tcp.local.",
        addresses=[socket.inet_aton(ip)],
        port=port,
        properties={k: v.encode("utf-8") for k, v in desc.items()},
    )
    zeroconf.register_service(info)
    print(f"[mDNS] Registered service '{node_name}' ({ip}:{port}) as _pkghive._tcp.local.")
    return zeroconf, info


# ------------------- MAIN ENTRY -------------------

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
