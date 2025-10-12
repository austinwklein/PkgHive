#!/usr/bin/env python3
# pkghive_advertiser.py
# Usage: python src/pkghive_advertiser.py <node_name> <port>
# Example: python src/pkghive_advertiser.py nodeA 5000

import socket
import sys
import json
import time
from zeroconf import ServiceInfo, Zeroconf

def get_local_ip():
    # Try to get a reasonable non-loopback IPv4 address for advertisement.
    # Falls back to 127.0.0.1 if nothing found.
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        # doesn't actually connect, just used to get local IP
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return "127.0.0.1"

def advertise(node_name: str, port: int, ttl: int = 60):
    zeroconf = Zeroconf()
    ip = get_local_ip()
    desc = {
        "node": node_name,
        "note": "pkghive test advertiser"
    }
    info = ServiceInfo(
        "_pkgshare._tcp.local.",
        f"{node_name}._pkgshare._tcp.local.",
        addresses=[socket.inet_aton(ip)],
        port=port,
        properties={k: json.dumps(v) if not isinstance(v, bytes) else v for k, v in desc.items()}
    )
    zeroconf.register_service(info)
    print(f"[mDNS advertise] {node_name} @ {ip}:{port} (service type: _pkgshare._tcp.local.)")
    try:
        while True:
            time.sleep(ttl)
    except KeyboardInterrupt:
        print("\nUnregistering and closing zeroconf...")
    finally:
        try:
            zeroconf.unregister_service(info)
        except Exception:
            pass
        zeroconf.close()

if __name__ == "__main__":
    if len(sys.argv) < 3:
        print("Usage: python src/pkghive_advertiser.py <node_name> <port>")
        sys.exit(1)
    node = sys.argv[1]
    port = int(sys.argv[2])
    advertise(node, port)

def update_service(self, zeroconf, type_, name):
    """Handle updates to existing services (future-proof for Zeroconf)."""
    pass