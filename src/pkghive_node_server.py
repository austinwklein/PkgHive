#!/usr/bin/env python3
"""
PkgHive Node Server
-------------------
- Serves /manifest by reading JSON data from /var/cache/pkghive/
- Advertises via mDNS as _pkghive._tcp.local.
- Runs until interrupted; shuts down cleanly.
"""

from urllib.parse import parse_qs, urlparse
import json
import os
import socket
import ssl
import sys
import threading
import time
import signal
import shutil
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from zeroconf import Zeroconf, ServiceInfo, ServiceBrowser

import pkghive_access
import pkghive_cache
import pkghive_config
import pkghive_control
import pkghive_node_info as info_mod
import pkghive_plugins
import pkghive_prune
import pkghive_stats
import pkghive_tls
import pkghive_warm
from pkghive_node_search import NodeListener

SERVICE_TYPE = "_pkghive._tcp.local."
PKG_DIR = "/var/cache/pkghive"
DEFAULT_PORT = 5000

# Filled in by main(); read by the request handler.
PLUGINS = []
UPGRADES = {"state": "pending", "at": None, "items": [], "error": None, "warnings": []}
NODE = {"id": "", "name": "", "host": "", "ip": "", "port": 0, "tags": {},
        "plugins": ["core"], "started": time.time(), "listener": None,
        "tls": False, "fp": "", "token": ""}
JOBS = pkghive_control.Jobs()
RATE = pkghive_control.RateLimit()
RATE_REQ = pkghive_control.RateLimit(limit=10)   # every access request counts, wanted or not
ACCESS = pkghive_access.Access()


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


# ------------------- Status / peers -------------------

def disk_free():
    for d in pkghive_cache.cache_dirs() + ["/var/cache", "/"]:
        try:
            return shutil.disk_usage(d).free
        except OSError:
            continue
    return 0


def build_status():
    index = pkghive_cache.build_index()
    sizes = []
    for path in index.values():
        try:
            sizes.append(os.path.getsize(path))
        except OSError:
            pass
    cfg = pkghive_config.load()
    return {
        "id": NODE["id"], "name": NODE["name"], "host": NODE["host"],
        "version": info_mod.VERSION, "ip": NODE["ip"], "port": NODE["port"],
        "tags": NODE["tags"], "plugins": NODE["plugins"],
        "plugin_status": {p.name: p.status() for p in PLUGINS},
        "uptime_s": int(time.time() - NODE["started"]),
        "cache": {"packages": len(sizes), "bytes": sum(sizes),
                  "limit_bytes": int(cfg["storage"]["max_cache_gb"] * 1024 ** 3),
                  "versions": cfg["storage"]["max_versions"],
                  "disk_free_bytes": disk_free()},
        "sharing": {"use_peers": cfg["sharing"]["use_peers"], "serve": cfg["sharing"]["serve"]},
        "stats": pkghive_stats.summary(),
        "tls": {"enabled": NODE["tls"], "fingerprint": NODE["fp"]},
        "jobs": JOBS.snapshot(),
        "access": {"pending": ACCESS.pending_count()},
        "warming": {"enabled": cfg["warming"]["enabled"], "schedule": cfg["warming"]["schedule"],
                    **pkghive_warm.status()},
    }


def build_config():
    """Effective configuration (read only). Changing it still means editing the
    config file or running `pkghive settings` on the node."""
    keep = info_mod._config_table("vault_keep")
    keep = keep if isinstance(keep, dict) else {}
    return {"path": pkghive_config.CONFIG_PATH, "settings": pkghive_config.load(),
            "tags": NODE["tags"],
            "vault_keep": {"releases": [str(x) for x in keep.get("releases", [])],
                           "arches": [str(x) for x in keep.get("arches", [])]},
            "static_peers": [f"{n['addresses'][0]}:{n['port']}" for n in info_mod.static_peers()]}


UPGRADE_REFRESH_S = 1800


def refresh_upgrades():
    """Ask dnf what is pending and where each package could come from (never downloads)."""
    import pkghive_upgrade  # imported late: it pulls in zeroconf discovery helpers
    try:
        nodes = []
        if pkghive_config.get("sharing", "use_peers"):
            nodes = peer_targets()
        items = pkghive_upgrade.plan(nodes)
        items = [{k: v for k, v in i.items() if not k.startswith("_")} for i in items]
        UPGRADES.update(state="ready", at=int(time.time()), items=items, error=None,
                        warnings=sorted(set(pkghive_upgrade.WARNINGS)))
    except (Exception, SystemExit) as e:  # dnf missing, offline, ...
        UPGRADES.update(state="error", at=int(time.time()), error=str(e)[:300])


def upgrades_loop():
    time.sleep(20)  # let mDNS find the other nodes first
    while True:
        refresh_upgrades()
        time.sleep(UPGRADE_REFRESH_S)


def build_peers():
    """Other nodes seen over mDNS plus statically configured ones (never ourselves)."""
    peers = []
    listener = NODE["listener"]
    found = list(listener.services.values()) if listener else []
    for n in found + info_mod.static_peers():
        if n.get("removed"):
            continue
        props = n.get("properties", {})
        if props.get("id") == NODE["id"]:
            continue
        peers.append({"id": props.get("id"), "name": n["node_name"],
                      "addresses": n["addresses"], "port": n["port"],
                      "version": props.get("version"),
                      "plugins": str(props.get("plugins", "core")).split(","),
                      "tags": props.get("tags", {}) if isinstance(props.get("tags"), dict) else {},
                      "static": bool(props.get("static")),
                      "tls": pkghive_tls.is_tls(props.get("tls", "")), "fp": props.get("fp")})
    return peers


def peer_targets():
    """Peers in the shape the upgrade and warming code expects (address, port, TLS pin)."""
    return [{"addresses": p["addresses"], "port": p["port"],
             "properties": {"tls": "1" if p["tls"] else "", "fp": p["fp"]}} for p in build_peers()]


# ------------------- Control actions -------------------

def _warm_job(use_mirror):
    cfg = pkghive_config.load()
    cfg["warming"]["use_mirror"] = use_mirror and cfg["warming"]["use_mirror"]
    return pkghive_warm.run_once(peer_targets(), cfg)


# Settings read once at start: changing them only takes effect after a restart
RESTART_KEYS = {("sharing", "port"), ("security", "tls"), ("vault", "enabled")}


def handle_control(action, body):
    """Run one authenticated control action. Returns (http_status, json_object)."""
    if action == "upgrade":  # fetch pending upgrades from peers only
        started = JOBS.start("upgrade", lambda: _warm_job(False))
    elif action == "warm":  # one warming pass now, as configured
        started = JOBS.start("warm", lambda: _warm_job(True))
    elif action == "prune":
        started = JOBS.start("prune", lambda: pkghive_prune.run(log=lambda *_: None))
    elif action == "refresh":
        started = JOBS.start("refresh", lambda: refresh_upgrades() or {"items": len(UPGRADES["items"])})
    elif action == "access":
        return handle_access(body)
    elif action == "config":
        clean, errors = pkghive_control.validate_settings(body.get("settings"))
        if errors or not clean:
            return 400, {"error": "; ".join(errors) or "no settings given"}
        before = pkghive_config.load()
        try:
            cfg = pkghive_control.apply_settings(clean)
        except OSError as e:
            return 500, {"error": f"could not write {pkghive_config.CONFIG_PATH}: {e}"}
        print(f"[control] settings changed: {sorted((s, k) for s, t in clean.items() for k in t)}", flush=True)
        return 200, {"ok": True, "settings": cfg, "restart_needed": sorted(
            f"{s}.{k}" for s, t in clean.items() for k, v in t.items()
            if (s, k) in RESTART_KEYS and before[s][k] != v)}
    else:
        return 404, {"error": f"unknown action '{action[:40]}'"}
    print(f"[control] {action} {'started' if started else 'already running'}", flush=True)
    return (202 if started else 409), {"ok": started, "action": action,
                                       "error": None if started else "already running"}


def handle_access(body):
    """list, approve, deny or revoke dashboard keys. Returns (http_status, json_object)."""
    op, key = body.get("op", "list"), body.get("key")
    try:
        if op == "approve":
            ACCESS.approve(key, by=body.get("by") or "dashboard")
        elif op == "deny":
            ACCESS.deny(key)
        elif op == "revoke":
            ACCESS.revoke(key)
        elif op != "list":
            return 400, {"error": "op must be list, approve, deny or revoke"}
    except pkghive_access.AccessError as e:
        return 404, {"error": str(e)}
    if op != "list":
        print(f"[access] {op} {str(key)[:12]}", flush=True)
    return 200, {"ok": True, **ACCESS.listing()}


# ------------------- HTTP Server -------------------

class QuietServer(ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, client_address):
        # a plain-HTTP probe on the TLS port, a client that hung up: not worth a traceback
        exc = sys.exc_info()[1]
        if isinstance(exc, (ssl.SSLError, ConnectionError, TimeoutError)):
            return
        super().handle_error(request, client_address)


class ManifestHandler(BaseHTTPRequestHandler):
    def _blob(self, send_body):
        """HEAD/GET /blob/<sha256>: serve an RPM from the dnf cache by hash."""
        sha = self.path.split("?", 1)[0][len("/blob/"):]
        path = pkghive_cache.lookup(sha) if pkghive_config.get("sharing", "serve") else None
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
            pkghive_stats.record("served", size=size, sha=sha)

    timeout = 60  # a client that stalls cannot hold a thread forever

    def _json(self, obj, code=200):
        body = info_mod.to_json(obj)
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _read_json(self, limit):
        """The request body as (raw bytes, object). Sends the error reply and returns None on a bad body."""
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            self._json({"error": "bad Content-Length"}, 400)
            return None
        if length > limit:
            self._json({"error": "request too large"}, 413)
            return None
        raw = self.rfile.read(length) if length else b""
        try:
            body = json.loads(raw or b"{}")
        except ValueError:
            self._json({"error": "body must be JSON"}, 400)
            return None
        if not isinstance(body, dict):
            self._json({"error": "body must be a JSON object"}, 400)
            return None
        return raw, body

    def _access_request(self):
        """POST /access/request: a dashboard asks to be trusted. Open to anyone, rate limited, grants nothing
        by itself unless the request also carries the local control token."""
        who = self.client_address[0]
        if not RATE_REQ.allowed(who):
            return self._json({"error": "too many requests, try again later"}, 429)
        RATE_REQ.fail(who)
        parsed = self._read_json(4096)
        if parsed is None:
            return
        body = parsed[1]
        trusted = pkghive_control.check(self.headers.get("Authorization", ""), NODE["token"])
        try:
            state = ACCESS.request(body.get("key"), body.get("name"), who, trusted)
        except pkghive_access.AccessError as e:
            return self._json({"error": str(e)}, 400)
        print(f"[access] request from {who} ({pkghive_access.clean_name(body.get('name'))}): {state}", flush=True)
        self._json({"state": state, "node": NODE["name"]}, 200)

    def _authenticate(self, path, raw):
        """Who is calling a control endpoint: a dashboard's key name, 'token', or None (reply already counted)."""
        h = self.headers
        who = self.client_address[0]
        if h.get("X-PkgHive-Key"):
            entry, why = ACCESS.verify("POST", path, h.get("X-PkgHive-Key"), h.get("X-PkgHive-Time"),
                                       h.get("X-PkgHive-Nonce"), h.get("X-PkgHive-Signature"), raw)
            if entry:
                return entry.get("name", "dashboard")
        else:
            why = "bad or missing token"
            if pkghive_control.check(h.get("Authorization", ""), NODE["token"]):
                return "token"
        RATE.fail(who)
        print(f"[control] rejected request from {who}: {why}", flush=True)
        return None

    def do_POST(self):
        path = self.path.split("?", 1)[0]
        if path == "/access/request":
            return self._access_request()
        if not path.startswith("/control/"):
            self.send_response(404)
            self.end_headers()
            return
        if not RATE.allowed(self.client_address[0]):
            return self._json({"error": "too many failed attempts, try again later"}, 429)
        parsed = self._read_json(65536)
        if parsed is None:
            return
        raw, body = parsed
        if self._authenticate(path, raw) is None:
            return self._json({"error": "unauthorized"}, 401)
        code, obj = handle_control(path[len("/control/"):], body)
        self._json(obj, code)

    def do_HEAD(self):
        if self.path.startswith("/blob/"):
            self._blob(send_body=False)
        else:
            self.send_response(404)
            self.end_headers()

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path.startswith("/blob/"):
            self._blob(send_body=True)
        elif path == "/access/state":
            key = parse_qs(urlparse(self.path).query).get("key", [""])[0]
            state = ACCESS.state(key)
            self._json({"state": state})
        elif path == "/status":
            self._json(build_status())
        elif path == "/peers":
            self._json({"peers": build_peers()})
        elif path == "/inventory":
            # serve=false: still answer, but advertise nothing to download
            items = info_mod.inventory(pkghive_cache.build_index()) \
                if pkghive_config.get("sharing", "serve") else []
            self._json({"node": NODE["id"], "count": len(items),
                        "bytes": sum(i["size"] for i in items), "items": items})
        elif path == "/config":
            self._json(build_config())
        elif path == "/upgrades":
            self._json(UPGRADES)
        elif path.startswith("/vault/") and any(
                (obj := p.handle_get(path)) is not None for p in PLUGINS):
            self._json(obj)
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


def start_http_server(ip, port, tls_context=None):
    """Start the HTTP server (auto-increment port if in use)."""
    while True:
        try:
            server = QuietServer(("0.0.0.0", port), ManifestHandler)
            break
        except OSError as e:
            if e.errno == 98:  # Address already in use
                print(f"[HTTP] Port {port} in use, trying next one...")
                port += 1
            else:
                raise

    if tls_context:
        # handshake happens in the handler thread, so one slow client cannot block accept()
        server.socket = tls_context.wrap_socket(server.socket, server_side=True,
                                                do_handshake_on_connect=False)

    def serve():
        server.serve_forever()

    thread = threading.Thread(target=serve, daemon=True)
    thread.start()
    scheme = "https" if tls_context else "http"
    print(f"[HTTP] Serving on 0.0.0.0:{port} (advertised as {scheme}://{ip}:{port})")
    return server, port


# ------------------- mDNS Advertise -------------------

def advertise_service(node_name, ip, port):
    zeroconf = Zeroconf()
    info = ServiceInfo(
        SERVICE_TYPE,
        f"{node_name}.{SERVICE_TYPE}",
        addresses=[socket.inet_aton(ip)],
        port=port,
        properties={
            "description": "PkgHive Node",
            "id": NODE["id"],
            "name": node_name,
            "version": info_mod.VERSION,
            "tags": json.dumps(NODE["tags"], separators=(",", ":")),
            "plugins": ",".join(NODE["plugins"]),
            "tls": "1" if NODE["tls"] else "",
            "fp": NODE["fp"],
        },
    )
    # allow_name_change: a restarted container may still have a stale record around
    zeroconf.register_service(info, allow_name_change=True)
    print(f"[mDNS] Advertised node '{node_name}' at {ip}:{port}")
    return zeroconf, info


# ------------------- Main -------------------

def main():
    ip = get_local_ip()
    port = pkghive_config.get("sharing", "port")
    host = get_local_hostname()

    NODE["id"] = info_mod.node_id()
    NODE["tags"] = info_mod.tags()
    PLUGINS.extend(pkghive_plugins.load())
    NODE["plugins"] = ["core"] + [p.name for p in PLUGINS]
    NODE["host"], NODE["ip"] = host, ip
    # Stable name: same host + id gives the same name after a restart
    node_name = f"pkghive-{host}-{NODE['id'][:6]}"
    NODE["name"] = node_name

    tls_context = None
    if pkghive_config.get("security", "tls"):
        try:
            cert, key, fp = pkghive_tls.ensure_identity(NODE["id"], host or "", ip)
            tls_context = pkghive_tls.server_context(cert, key)
            NODE["tls"], NODE["fp"] = True, fp
        except (RuntimeError, OSError, ssl.SSLError) as e:
            print(f"[TLS] disabled: {e}", flush=True)
    NODE["token"] = pkghive_control.load_token()

    http_server, actual_port = start_http_server(ip, port, tls_context)
    NODE["port"] = actual_port
    print(f"PKGHIVE_NODE_STARTED::{node_name}::{ip}:{actual_port}", flush=True)
    if NODE["tls"]:
        print(f"[TLS] certificate fingerprint sha256:{NODE['fp']}", flush=True)

    zeroconf, info = advertise_service(node_name, ip, actual_port)

    # Keep a live list of the other nodes for /peers
    NODE["listener"] = NodeListener()
    threading.Thread(target=upgrades_loop, daemon=True, name="upgrades").start()
    pkghive_warm.start(peer_targets)
    ServiceBrowser(zeroconf, SERVICE_TYPE, NODE["listener"])

    ctx = {"id": NODE["id"], "name": node_name, "tags": NODE["tags"], "peers": build_peers}
    for p in PLUGINS:
        p.start(ctx)

    # Graceful shutdown
    def shutdown(signum, frame):
        print("\n[System] Shutting down node...")
        for p in PLUGINS:
            p.stop()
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