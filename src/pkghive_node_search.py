#!/usr/bin/env python3
"""
Discover all local PkgHive nodes via mDNS (_pkghive._tcp.local.)
"""

import argparse
import socket
import json
import time
from zeroconf import Zeroconf, ServiceBrowser, ServiceInfo

SERVICE_TYPE = "_pkghive._tcp.local."

def decode_props(props):
    decoded = {}
    for k, v in props.items():
        try: key = k.decode() if isinstance(k, bytes) else k
        except: key = str(k)
        try: val = v.decode() if isinstance(v, bytes) else v
        except: val = v
        try: decoded[key] = json.loads(val)
        except: decoded[key] = val
    return decoded

class NodeListener:
    def __init__(self):
        self.services = {}

    def remove_service(self, zeroconf, type_, name):
        if name in self.services:
            self.services[name]['removed'] = True

    def add_service(self, zeroconf, type_, name):
        info = zeroconf.get_service_info(type_, name, timeout=2000)
        if not info:
            return
        props = decode_props(info.properties or {})
        addrs = []
        for a in info.addresses:
            try: addrs.append(socket.inet_ntoa(a))
            except: addrs.append(str(a))
        self.services[name] = {
            "service_name": name,
            "node_name": props.get("node", name),
            "addresses": addrs,
            "port": info.port,
            "properties": props,
            "removed": False
        }

    def update_service(self, zeroconf, type_, name):
        """Handle updates to existing services (future-proof for Zeroconf)."""
        pass

def discover(timeout: float = 5.0):
    zeroconf = Zeroconf()
    listener = NodeListener()
    ServiceBrowser(zeroconf, SERVICE_TYPE, listener)
    time.sleep(timeout)
    zeroconf.close()
    return [v for v in listener.services.values() if not v.get('removed', False)]

def print_nodes(nodes):
    if not nodes:
        print("No PkgHive nodes discovered.")
        return
    print(f"\nDiscovered {len(nodes)} PkgHive node(s):\n")
    for i, n in enumerate(nodes, 1):
        print(f"[{i}] {n['node_name']} @ {', '.join(n['addresses'])}:{n['port']}")
        if n['properties']:
            props_str = ", ".join(f"{k}={v}" for k, v in n['properties'].items())
            print(f"    properties: {props_str}")
    print()

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="pkghive node-search")
    parser.add_argument("--timeout", type=float, default=2.0, help="Discovery time in seconds")
    args = parser.parse_args()

    print(f"Searching for PkgHive nodes for {args.timeout:.1f}s...")
    nodes = discover(timeout=args.timeout)
    print_nodes(nodes)
