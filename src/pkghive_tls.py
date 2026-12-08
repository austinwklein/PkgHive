#!/usr/bin/env python3
"""
PkgHive TLS
-----------
Every node makes its own self-signed certificate on first start (needs the `openssl` command) and
advertises its SHA-256 fingerprint over mDNS (`fp`, with `tls=1`).

Clients do not use a certificate authority. They pin the fingerprint instead:
  * the dashboard pins the core node's certificate you configured: that is what protects the control token
  * peers pin the fingerprint advertised over mDNS: this encrypts transfers; package hashes are what
    prove the files are right (an attacker who can spoof mDNS can still not make a wrong file pass)
"""

import hashlib
import http.client
import os
import socket
import ssl
import subprocess
import tempfile
import urllib.parse

DEFAULT_STATE_DIR = "/var/lib/pkghive"


class TlsError(OSError):
    """The certificate a node presented is not the one we expected."""


class HttpStatus(OSError):
    """The node answered with an error status (404, 401, ...)."""

    def __init__(self, status, url):
        super().__init__(f"HTTP {status} from {url}")
        self.status = status


def state_dir():
    return os.environ.get("PKGHIVE_STATE_DIR", DEFAULT_STATE_DIR)


def fingerprint(der):
    return hashlib.sha256(der).hexdigest()


def fingerprint_pem(path):
    with open(path, "r", encoding="ascii") as f:
        return fingerprint(ssl.PEM_cert_to_DER_cert(f.read()))


def ensure_identity(node_id="", host="", ip="", directory=None):
    """Return (cert_path, key_path, fingerprint), creating the certificate on first use.

    Raises RuntimeError when it cannot be made (no `openssl`, read-only disk...)."""
    d = os.path.join(directory or state_dir(), "tls")
    cert, key = os.path.join(d, "cert.pem"), os.path.join(d, "key.pem")
    if not (os.path.exists(cert) and os.path.exists(key)):
        os.makedirs(d, mode=0o755, exist_ok=True)
        names = ["DNS:localhost", "IP:127.0.0.1"]
        if host:
            names.append("DNS:" + host)
        if ip:
            names.append("IP:" + ip)
        tmp = tempfile.mkdtemp(dir=d)
        try:
            tcert, tkey = os.path.join(tmp, "cert.pem"), os.path.join(tmp, "key.pem")
            subprocess.run(
                ["openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1",
                 "-nodes", "-keyout", tkey, "-out", tcert, "-days", "3650",
                 "-subj", "/CN=pkghive-" + (node_id[:12] or "node"),
                 "-addext", "subjectAltName=" + ",".join(names)],
                check=True, capture_output=True, text=True)
            os.chmod(tkey, 0o600)
            os.chmod(tcert, 0o644)
            os.replace(tkey, key)
            os.replace(tcert, cert)
        except (OSError, subprocess.CalledProcessError) as e:
            detail = getattr(e, "stderr", "") or str(e)
            raise RuntimeError(f"cannot create the TLS certificate: {detail.strip()[:200]}")
        finally:
            for name in os.listdir(tmp):
                try:
                    os.unlink(os.path.join(tmp, name))
                except OSError:
                    pass
            try:
                os.rmdir(tmp)
            except OSError:
                pass
    return cert, key, fingerprint_pem(cert)


def server_context(cert, key):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(cert, key)
    return ctx


def _client_context():
    # No CA: the fingerprint check in open_url() is what authenticates the node
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    return ctx


class Response:
    """What open_url() returns: status, headers, read(), usable in a `with` block."""

    def __init__(self, conn, resp):
        self.conn, self.resp = conn, resp
        self.status, self.headers = resp.status, resp.headers

    def read(self, n=-1):
        return self.resp.read(None if n is None or n < 0 else n)

    def close(self):
        try:
            self.resp.close()
        finally:
            self.conn.close()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()


def open_url(url, fp=None, method="GET", headers=None, body=None, timeout=10):
    """http:// or https:// request. For https with `fp`, the node's certificate must match it.

    Raises TlsError on a fingerprint mismatch and HttpStatus for status >= 400."""
    u = urllib.parse.urlsplit(url)
    secure = u.scheme == "https"
    port = u.port or (443 if secure else 80)
    target = (u.path or "/") + ("?" + u.query if u.query else "")
    if secure:
        conn = http.client.HTTPSConnection(u.hostname, port, timeout=timeout, context=_client_context())
    else:
        conn = http.client.HTTPConnection(u.hostname, port, timeout=timeout)
    try:
        conn.connect()
        if secure and fp:
            seen = fingerprint(conn.sock.getpeercert(binary_form=True))
            if seen != fp.lower():
                raise TlsError(f"certificate of {u.hostname}:{port} does not match the expected fingerprint")
        conn.request(method, target, body=body, headers=headers or {})
        resp = conn.getresponse()
    except Exception:
        conn.close()
        raise
    if resp.status >= 400:
        resp.close()
        conn.close()
        raise HttpStatus(resp.status, url)
    return Response(conn, resp)


def is_tls(value):
    return str(value).lower() in ("1", "true", "yes")


def node_base(addr, port, tls=False, fp=None):
    """(base_url, fingerprint_to_pin) for one address of a node."""
    return f"{'https' if is_tls(tls) else 'http'}://{addr}:{port}", (fp or None)


def node_target(node, addr):
    """Same, from a discovered node dict (as mDNS / static peers give it)."""
    props = node.get("properties") or {}
    return node_base(addr, node["port"], props.get("tls", ""), props.get("fp"))
