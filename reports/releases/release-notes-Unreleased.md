# Unreleased — gateway transport

- New transport-capable installations default to HTTP; HTTPS is optional.
- Legacy 1.0.1 remains HTTPS and uses its pinned legacy Compose.
- Installer supports persistent SAN certificates or a provided PEM certificate/key.
- First migration requires a compatible published image and container recreation.
  Subsequent transport-only changes reload nginx; API key and weights are retained.
- HTTP is plaintext: use a trusted isolated network or TLS.
- Gateway tests exercise real nginx, mock engine, authentication, cookies,
  SSE/tool forwarding, health and rollback; installer tests use Docker mocks.
- H100 live validation, independent review, image build/publication and
  release pinning remain separate gates. No new image digest is claimed.

Release gate: only after publishing and verifying the new image, set
`gateway_transport_version: "1"` on that new release entry in
`install-manifest.json`, pin its actual registry digest, update the stable
selection and recompute `MANIFEST_SHA256` in the same commit. Do not mark
older releases as transport-capable.
