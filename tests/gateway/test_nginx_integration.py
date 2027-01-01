"""Real nginx + mock Perence + real auth, without CUDA or Docker."""
import importlib.util
import json
import pathlib
import shutil
import socket
import ssl
import subprocess
import tempfile
import threading
import time
import unittest
from http.client import HTTPConnection, HTTPSConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = pathlib.Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("gateway_auth_integration", ROOT / "scripts/gateway/auth.py")
auth = importlib.util.module_from_spec(spec)
spec.loader.exec_module(auth)


class Engine(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        data = b'{"ok":true}' if self.path == "/health" else b'{"data":[{"id":"qwen4"}]}'
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        data = b'data: {"choices":[{"delta":{"tool_calls":[]}}]}\n\ndata: [DONE]\n\n' if body.get("stream") else b'{"choices":[{"message":{"content":"OK"}}]}'
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream" if body.get("stream") else "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


@unittest.skipUnless(shutil.which("nginx"), "real nginx binary is unavailable")
class NginxIntegration(unittest.TestCase):
    def test_http_https_and_reload(self):
        auth.token = b"a" * 64
        auth.sessions.clear()
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            for name in ("body", "proxy", "fastcgi", "uwsgi", "scgi"):
                (root / name).mkdir()
            cert, key = root / "server.crt", root / "server.key"
            subprocess.run(["openssl", "req", "-x509", "-nodes", "-newkey", "rsa:2048", "-days", "1",
                            "-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost,IP:127.0.0.1",
                            "-out", str(cert), "-keyout", str(key)], check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            authorities = ssl.create_default_context(cafile=str(cert))
            servers = [ThreadingHTTPServer(("127.0.0.1", 0), handler) for handler in (auth.Handler, Engine, Engine)]
            for server in servers:
                threading.Thread(target=server.serve_forever, daemon=True).start()
            with socket.socket() as sock:
                sock.bind(("127.0.0.1", 0))
                port = sock.getsockname()[1]
            config = (ROOT / "scripts/gateway/nginx.conf").read_text()
            config = config.replace("/tmp/", str(root) + "/")
            for old, server in zip((9100, 18000, 7777), servers):
                config = config.replace(f"127.0.0.1:{old}", f"127.0.0.1:{server.server_port}")
            conf_file = root / "nginx.conf"
            conf_file.write_text(config)
            listen = root / "efesto-transport.conf"
            listen.write_text(f"listen 127.0.0.1:{port};\nset $efesto_origin_scheme $scheme;\n")
            command = ["nginx", "-p", str(root), "-c", str(conf_file)]
            nginx = subprocess.Popen(command + ["-g", "daemon off;"], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
            def request(scheme, path, headers=None, method="GET", body=None):
                connection = (HTTPConnection("127.0.0.1", port, timeout=2) if scheme == "http" else
                              HTTPSConnection("127.0.0.1", port, timeout=2, context=authorities))
                try:
                    connection.request(method, path, headers=headers or {}, body=body)
                    response = connection.getresponse()
                    return response.status, response.getheader("Set-Cookie"), response.read()
                finally:
                    connection.close()
            def wait_for(scheme):
                for _ in range(50):
                    try:
                        if request(scheme, "/health")[0] == 200:
                            return
                    except (OSError, EOFError):
                        pass
                    time.sleep(.1)
                self.fail(f"nginx did not become ready in {scheme} mode")
            try:
                bearer = {"Authorization": "Bearer " + auth.token.decode()}
                for scheme in ("http", "https", "http"):
                    wait_for(scheme)
                    self.assertEqual(request(scheme, "/v1/models")[0], 401)
                    self.assertEqual(request(scheme, "/v1/models", bearer)[0], 200)
                    self.assertEqual(request(scheme, "/ui/")[0], 302)
                    status, cookie, _ = request(scheme, "/ui/login",
                        {"Origin": f"{scheme}://127.0.0.1:{port}", "Content-Type": "application/x-www-form-urlencoded"},
                        "POST", "token=" + auth.token.decode())
                    self.assertEqual(status, 303)
                    self.assertEqual("; Secure" in cookie, scheme == "https")
                    self.assertEqual(request(scheme, "/ui/", {"Cookie": cookie.split(";",1)[0]})[0], 200)
                    data = json.dumps({"model":"qwen4","stream":True,"tools":[{"type":"function"}]})
                    status, _, response = request(scheme, "/v1/chat/completions",
                        {**bearer, "Content-Type": "application/json"}, "POST", data)
                    self.assertEqual(status, 200)
                    self.assertIn(b"data: [DONE]", response)
                    if scheme == "http":
                        listen.write_text(f"listen 127.0.0.1:{port} ssl;\nssl_certificate {cert};\nssl_certificate_key {key};\nssl_protocols TLSv1.2 TLSv1.3;\nset $efesto_origin_scheme https;\n")
                    else:
                        listen.write_text(f"listen 127.0.0.1:{port};\nset $efesto_origin_scheme $scheme;\n")
                    subprocess.run(command + ["-t"], check=True, capture_output=True)
                    subprocess.run(command + ["-s", "reload"], check=True, capture_output=True)
            finally:
                nginx.terminate()
                try:
                    nginx.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    nginx.kill()
                    nginx.wait()
                nginx.stderr.close()
                for server in servers:
                    server.shutdown()
                    server.server_close()


if __name__ == "__main__":
    unittest.main()
