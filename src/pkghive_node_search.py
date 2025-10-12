#!/usr/bin/env python3
# pkghive_node_search.py
# Usage: python src/pkghive_node_search.py [--timeout SECONDS]
# Example: python src/pkghive_node_search.py --timeout 4

import argparse
import socket
import json
import time
from zeroconf import Zeroconf, ServiceBrowser, ServiceStateChange

SERVICE_TYPE = "_pkgshare._tcp.local."

def decode_props(props):
    decoded = {}
    for k, v in props.items():
        # zeroconf returns bytes on some platforms; decode if necessary
        try:
            key = k.decode() if isinstance(k, bytes) else k
        except Exception:
            key = str(k)
        try:
            val = v.decode() if isinstance(v, bytes) else v
        except Exception:
            val = v
        # Try to parse JSON-encoded values (we sometimes store JSON strings)
        try:
            parsed = json.loads(val)
            decoded[key] = parsed
        except Exception:
            decoded[key] = val
    return decoded

class NodeListener:
    def __init__(self):
        # key: service name, value: dict with node info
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
            try:
                addrs.append(socket.inet_ntoa(a))
            except Exception:
                # handle IPv6 or other forms
                try:
                    addrs.append(socket.inet_ntop(socket.AF_INET6, a))
                except Exception:
                    addrs.append(str(a))
        node = {
            "service_name": name,
            "node_name": props.get("node") or name,
            "addresses": addrs,
            "port": info.port,
            "properties": props,
            "removed": False
        }
        self.services[name] = node

    def update_service(self, zeroconf, type_, name):
        """Handle updates to existing services (future-proof for Zeroconf)."""
        pass

def discover(timeout: float = 5.0):
    zeroconf = Zeroconf()
    listener = NodeListener()
    browser = ServiceBrowser(zeroconf, SERVICE_TYPE, listener)
    # wait for some time to collect announcements
    try:
        time.sleep(timeout)
    finally:
        zeroconf.close()
    # return a list of nodes
    # filter out removed services (if any were removed during discovery window)
    nodes = [v for v in listener.services.values() if not v.get('removed', False)]
    return nodes

def print_nodes(nodes):
    if not nodes:
        print("No PkgHive nodes discovered.")
        return
    print(f"Discovered {len(nodes)} PkgHive node(s):\n")
    for i, n in enumerate(nodes, 1):
        print(f"[{i}] node_name: {n['node_name']}")
        print(f"    service:    {n['service_name']}")
        print(f"    addresses:  {', '.join(n['addresses'])}")
        print(f"    port:       {n['port']}")
        if n['properties']:
            print(f"    properties:")
            for k, v in n['properties'].items():
                print(f"       - {k}: {v}")
        print()

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="pkghive node-search — discover local pkghive nodes via mDNS")
    parser.add_argument("--timeout", type=float, default=4.0, help="seconds to wait for discovery (default 4.0)")
    args = parser.parse_args()
    print(f"Searching for PkgHive nodes for {args.timeout} seconds...")
    nodes = discover(timeout=args.timeout)
    print_nodes(nodes)
