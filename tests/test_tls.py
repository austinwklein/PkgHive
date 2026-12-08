import http.server
import os
import shutil
import ssl
import sys
import tempfile
import threading
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))
import pkghive_tls as t  # noqa: E402


class QuietServer(http.server.ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        pass  # clients that hang up on purpose (wrong fingerprint) are expected


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"hello"
        code = 200 if self.path == "/ok" else 404
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    do_HEAD = do_GET

    def log_message(self, *a):
        pass


@unittest.skipUnless(shutil.which("openssl"), "openssl not installed")
class Tls(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.dir = tempfile.mkdtemp()
        cls.cert, cls.key, cls.fp = t.ensure_identity("abcdef123456", "testhost", "127.0.0.1", cls.dir)
        ctx = t.server_context(cls.cert, cls.key)
        cls.server = QuietServer(("127.0.0.1", 0), Handler)
        cls.server.socket = ctx.wrap_socket(cls.server.socket, server_side=True)
        cls.port = cls.server.server_address[1]
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()
        cls.plain = QuietServer(("127.0.0.1", 0), Handler)
        cls.plain_port = cls.plain.server_address[1]
        threading.Thread(target=cls.plain.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.plain.shutdown()
        cls.server.server_close()
        cls.plain.server_close()
        shutil.rmtree(cls.dir, ignore_errors=True)

    def test_identity_is_stable_and_private(self):
        again = t.ensure_identity("abcdef123456", "testhost", "127.0.0.1", self.dir)
        self.assertEqual(again[2], self.fp)
        self.assertEqual(len(self.fp), 64)
        self.assertEqual(oct(os.stat(self.key).st_mode & 0o777), "0o600")

    def test_pinned_fingerprint_matches(self):
        with t.open_url(f"https://127.0.0.1:{self.port}/ok", self.fp) as r:
            self.assertEqual(r.status, 200)
            self.assertEqual(r.read(), b"hello")

    def test_wrong_fingerprint_is_refused(self):
        with self.assertRaises(t.TlsError):
            t.open_url(f"https://127.0.0.1:{self.port}/ok", "0" * 64)

    def test_no_pin_still_encrypts(self):
        with t.open_url(f"https://127.0.0.1:{self.port}/ok") as r:
            self.assertEqual(r.read(2), b"he")

    def test_status_errors_and_head(self):
        with self.assertRaises(t.HttpStatus) as cm:
            t.open_url(f"https://127.0.0.1:{self.port}/missing", self.fp)
        self.assertEqual(cm.exception.status, 404)
        with t.open_url(f"https://127.0.0.1:{self.port}/ok", self.fp, method="HEAD") as r:
            self.assertEqual(r.status, 200)

    def test_plain_http_still_works(self):
        with t.open_url(f"http://127.0.0.1:{self.plain_port}/ok") as r:
            self.assertEqual(r.read(), b"hello")

    def test_https_client_against_plain_server_fails(self):
        with self.assertRaises(OSError):
            t.open_url(f"https://127.0.0.1:{self.plain_port}/ok", self.fp, timeout=2)


class Targets(unittest.TestCase):
    def test_node_target(self):
        node = {"port": 5000, "properties": {"tls": "1", "fp": "ab" * 32}}
        self.assertEqual(t.node_target(node, "10.0.0.5"), ("https://10.0.0.5:5000", "ab" * 32))
        node = {"port": 5000, "properties": {"tls": "", "fp": ""}}
        self.assertEqual(t.node_target(node, "10.0.0.5"), ("http://10.0.0.5:5000", None))
        self.assertEqual(t.node_target({"port": 1}, "h"), ("http://h:1", None))


if __name__ == "__main__":
    unittest.main()
