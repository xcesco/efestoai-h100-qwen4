"""Non-GPU installer transport tests, with explicit fake Docker/curl."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
INSTALLER = ROOT / "install.sh"


class TransportInstall(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.inst = self.root / "install"
        self.inst.mkdir()
        self.secrets = self.inst / "secrets"
        self.secrets.mkdir()
        self.key = self.secrets / "api-key"
        self.key.write_text("a" * 64 + "\n")
        self.key.chmod(0o600)
        self.protocol = self.secrets / "gateway-protocol"
        self.protocol.write_text("https\n")
        self.envfile = self.inst / ".env"
        self.envfile.write_text('EFESTOAI_PROTOCOL="https"\nPERENCE_EXTRA_ARGS="--prefixes 8"\n')
        self.state = self.inst / ".installer-state"
        self.state.write_text(f"release=test\ncontainer_name=mock\nproject_name=mock\nport=8000\nbind=127.0.0.1\nalias=qwen4\nprotocol=https\ngateway_transport_version=1\nsecrets_dir={self.secrets}\nmodels_dir={self.inst / 'models'}\n")
        self.bin = self.root / "bin"
        self.bin.mkdir()
        (self.bin / "docker").write_text("""#!/bin/bash
echo "$*" >> "$CALLS"
if [[ "$*" == *"gateway-transport reload"* && -f "$FAIL_RELOAD" ]]; then
  rm -f "$FAIL_RELOAD"
  exit 1
fi
exit 0
""")
        (self.bin / "curl").write_text("""#!/bin/bash
if [[ "$*" == *'-w '* ]]; then printf 401; else echo '{"data":[{"id":"qwen4"}]}'; fi
""")
        for f in self.bin.iterdir():
            f.chmod(0o755)
        self.env = {**os.environ, "PATH": f"{self.bin}:{os.environ['PATH']}",
                    "CALLS": str(self.root / "calls"), "FAIL_RELOAD": str(self.root / "fail-reload")}

    def tearDown(self):
        self.temp.cleanup()

    def run_installer(self, *args, pipe=False):
        command = ["bash", str(INSTALLER), *args, "--dir", str(self.inst), "-y"]
        options = {}
        if pipe:
            command = ["bash", "-s", "--", *args, "--dir", str(self.inst), "-y"]
            options["input"] = INSTALLER.read_text()
        return subprocess.run(command, env=self.env, text=True, capture_output=True, timeout=20, **options)

    def test_http_reconfigure_piped_preserves_token_and_env(self):
        for _ in range(2):
            r = self.run_installer("--reconfigure", "--http", pipe=True)
            self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.protocol.read_text(), "http\n")
        self.assertIn('EFESTOAI_PROTOCOL="http"', self.envfile.read_text())
        self.assertIn('PERENCE_EXTRA_ARGS="--prefixes 8"', self.envfile.read_text())
        self.assertEqual(self.key.read_text(), "a" * 64 + "\n")
        calls = (self.root / "calls").read_text()
        self.assertIn("exec mock gateway-transport reload", calls)
        self.assertNotIn("compose", calls)
        self.assertFalse((self.secrets / "tls").exists())

    def test_https_generates_persistent_san_certificate(self):
        self.protocol.write_text("http\n")
        r = self.run_installer("--reconfigure", "--https", "--tls-hostname", "h100.example.test", "--no-start")
        self.assertEqual(r.returncode, 0, r.stderr)
        cert = self.secrets / "tls/server.crt"
        key = self.secrets / "tls/server.key"
        before = cert.read_bytes()
        details = subprocess.check_output(["openssl", "x509", "-in", str(cert), "-noout", "-ext", "subjectAltName"], text=True)
        self.assertIn("DNS:h100.example.test", details)
        self.assertEqual(key.stat().st_mode & 0o777, 0o600)
        r = self.run_installer("--reconfigure", "--http", "--no-start")
        self.assertEqual(r.returncode, 0, r.stderr)
        r = self.run_installer("--reconfigure", "--https", "--no-start")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(before, cert.read_bytes())

    def test_reload_failure_rolls_back(self):
        before = [p.read_bytes() for p in (self.envfile, self.state, self.protocol, self.key)]
        (self.root / "fail-reload").touch()
        r = self.run_installer("--reconfigure", "--http")
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(before, [p.read_bytes() for p in (self.envfile, self.state, self.protocol, self.key)])
        self.assertEqual((self.root / "calls").read_text().count("gateway-transport reload"), 2)

    def test_legacy_reconfiguration_refused_before_changes(self):
        self.state.write_text(self.state.read_text().replace("gateway_transport_version=1\n", ""))
        r = self.run_installer("--reconfigure", "--http")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("first migrate", r.stderr)
        self.assertEqual(self.protocol.read_text(), "https\n")
        self.assertFalse((self.root / "calls").exists())

    def test_custom_certificate_import_preserves_originals(self):
        cert, key = self.root / "custom.crt", self.root / "custom.key"
        subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                        "-days", "2", "-subj", "/CN=h100.example.test",
                        "-addext", "subjectAltName=DNS:h100.example.test",
                        "-keyout", str(key), "-out", str(cert)],
                       check=True, capture_output=True)
        old_cert, old_key = cert.read_bytes(), key.read_bytes()
        r = self.run_installer("--reconfigure", "--https", "--tls-cert", str(cert),
                               "--tls-key", str(key))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual((self.secrets / "tls/server.crt").read_bytes(), old_cert)
        self.assertEqual((self.secrets / "tls/server.key").read_bytes(), old_key)
        self.assertEqual(cert.read_bytes(), old_cert)
        self.assertEqual(key.read_bytes(), old_key)
        self.assertEqual((self.secrets / "tls/server.key").stat().st_mode & 0o777, 0o600)
        self.assertIn("gateway-transport reload", (self.root / "calls").read_text())

    def test_invalid_custom_pair_leaves_files_untouched(self):
        cert = self.root / "invalid.pem"
        cert.write_text("not a certificate")
        r = self.run_installer("--reconfigure", "--https", "--tls-cert", str(cert), "--tls-key", str(cert), "--no-start")
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(self.protocol.read_text(), "https\n")
        self.assertFalse((self.secrets / "tls").exists())

    def test_new_release_default_http_but_legacy_state_preserves_https(self):
        # Fixture only, no published image or digest change: mark the copied
        # manifest as transport-capable to exercise dry-run release selection.
        source = self.root / "fixture"
        source.mkdir()
        shutil.copytree(ROOT / "deploy", source / "deploy")
        manifest = json.loads((ROOT / "install-manifest.json").read_text())
        manifest["releases"][manifest["stable"]]["gateway_transport_version"] = "1"
        (source / "install-manifest.json").write_text(json.dumps(manifest))
        fresh = self.root / "new"
        base = ["bash", str(INSTALLER), "--dry-run", "-y", "--source-dir", str(source)]
        r = subprocess.run([*base, "--dir", str(fresh)], env=self.env, text=True, capture_output=True, timeout=20)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("protocol:       http", r.stdout)
        self.state.write_text(self.state.read_text().replace("protocol=https\n", "").replace("gateway_transport_version=1\n", ""))
        r = subprocess.run([*base, "--update", "--dir", str(self.inst)], env=self.env, text=True, capture_output=True, timeout=20)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("protocol:       https", r.stdout)


if __name__ == "__main__":
    unittest.main()
