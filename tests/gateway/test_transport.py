"""Non-GPU transport/auth tests; real nginx integration is separate."""
import importlib.util
import pathlib
import subprocess
import tempfile
import threading
import unittest
from http.client import HTTPConnection
from http.server import ThreadingHTTPServer

ROOT = pathlib.Path(__file__).resolve().parents[2]
HELPER = ROOT / "scripts/gateway/transport.sh"
spec = importlib.util.spec_from_file_location("gateway_auth", ROOT / "scripts/gateway/auth.py")
auth = importlib.util.module_from_spec(spec)
spec.loader.exec_module(auth)


class GatewayAuth(unittest.TestCase):
    def setUp(self):
        auth.token = b"a" * 64
        auth.sessions.clear()
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), auth.Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def request(self, path, method="GET", body=None, scheme="http", origin=None, cookie=None, headers=None):
        h = {"X-Original-Proto": scheme, "X-Original-Host": "host:8000"}
        if origin is not None:
            h["Origin"] = origin
        if cookie:
            h["Cookie"] = cookie
        h.update(headers or {})
        conn = HTTPConnection("127.0.0.1", self.server.server_port, timeout=5)
        conn.request(method, path, body=body, headers=h)
        response = conn.getresponse()
        result = response.status, response.getheader("Set-Cookie")
        response.read()
        conn.close()
        return result

    def test_api_auth_is_unchanged(self):
        self.assertEqual(self.request("/check-api")[0], 401)
        self.assertEqual(self.request("/check-api", headers={"Authorization": "Bearer " + auth.token.decode()})[0], 204)

    def test_http_and_https_sessions_are_isolated(self):
        for scheme in ("http", "https"):
            status, cookie = self.request("/login", "POST", "token=" + auth.token.decode(), scheme, scheme + "://host:8000")
            self.assertEqual(status, 303)
            self.assertIn("HttpOnly", cookie)
            self.assertIn("SameSite=Strict", cookie)
            self.assertEqual("; Secure" in cookie, scheme == "https")
            bare = cookie.split(";", 1)[0]
            self.assertEqual(self.request("/check-ui", scheme=scheme, cookie=bare)[0], 204)
            other = "https" if scheme == "http" else "http"
            alias = ("__Secure-perence" if other == "https" else "perence-http") + "=" + bare.split("=", 1)[1]
            self.assertEqual(self.request("/check-ui", scheme=other, cookie=alias)[0], 401)
            self.assertEqual(self.request("/logout", scheme=scheme, cookie=bare)[0], 303)
            self.assertEqual(self.request("/check-ui", scheme=scheme, cookie=bare)[0], 401)

    def test_invalid_origin_and_protocol(self):
        for scheme in ("http", "https"):
            self.assertEqual(self.request("/login", scheme=scheme, origin="https://evil.invalid")[0], 403)
        self.assertEqual(self.request("/login", scheme="bogus")[0], 403)


class Transport(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = pathlib.Path(self.tmp.name)
        self.secrets = self.root / "secrets"
        self.tls = self.secrets / "tls"
        self.tls.mkdir(parents=True)
        self.state = self.root / "state"
        self.state.mkdir()

    def tearDown(self):
        self.tmp.cleanup()

    def run_helper(self, action):
        return subprocess.run(
            ["bash", "-c", 'source "$1"; SECRETS_DIR="$2"; STATE_DIR="$3"; eval "$4"', "_",
             str(HELPER), str(self.secrets), str(self.state), action],
            capture_output=True, text=True, timeout=30
        )

    def cert(self, name):
        subprocess.run(["openssl", "req", "-x509", "-nodes", "-newkey", "rsa:2048", "-days", "1",
                        "-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost,IP:127.0.0.1",
                        "-keyout", str(self.tls / (name + ".key")), "-out", str(self.tls / (name + ".crt"))],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def test_http_without_certs_and_persistent_override(self):
        result = self.run_helper('render_transport http')
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout.strip(), "listen 8000;\nset $efesto_origin_scheme $scheme;")
        (self.secrets / "gateway-protocol").write_text("http\n")
        result = self.run_helper('EFESTOAI_PROTOCOL=https desired_protocol')
        self.assertEqual(result.stdout.strip(), "http")
        (self.secrets / "gateway-protocol").write_text("invalid\n")
        self.assertNotEqual(self.run_helper("desired_protocol").returncode, 0)

    def test_tls_missing_wrong_key_and_valid_cert(self):
        self.assertNotEqual(self.run_helper("render_transport https").returncode, 0)
        self.cert("server")
        result = self.run_helper("render_transport https")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("listen 8000 ssl;", result.stdout)
        self.cert("other")
        (self.tls / "other.key").replace(self.tls / "server.key")
        self.assertNotEqual(self.run_helper("render_transport https").returncode, 0)

    def test_reload_preserves_config_after_failed_probe(self):
        # Inject nginx/probe commands to exercise transactional logic without GPU.
        script = 'nginx(){ return 0; }; sleep(){ :; }; probe(){ [[ "$1" == http ]]; }; activate http; activate https 1'
        self.cert("server")
        result = self.run_helper(script)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("previous protocol restored", result.stderr)
        self.assertEqual((self.state / "efesto-protocol").read_text().strip(), "http")
        self.assertEqual((self.state / "efesto-transport.conf").read_text().strip(), "listen 8000;\nset $efesto_origin_scheme $scheme;")

if __name__ == "__main__":
    unittest.main()
