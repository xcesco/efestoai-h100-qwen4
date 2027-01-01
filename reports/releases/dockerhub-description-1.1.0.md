<!-- Hub short `description` (<=100 bytes):
     H100-only single-image Qwen4 H8 FP8 + DFlash2; HTTP default, optional persistent TLS; OpenAI API.
-->

# EfestoAI — H100 Qwen4

**EfestoAI** is a single-image, **H100-only** distribution of
[Perence](https://github.com/PcificLtd/perence) serving
**Qwen4-35B-A3B H8 FP8** with integrated **DFlash2 speculative
decoding**. The OpenAI-compatible API supports images, tool calling,
streaming and reasoning, with up to 1,048,576 tokens of shared KV context
(262,144 tokens per session at the default 4 slots). The served model name
is `qwen4`.

- **H100-only**: linux/amd64 and Hopper `sm_90a` exclusively (NVL 96 GB,
  SXM 80 GB or PCIe 80 GB). The installer refuses any other host.
- **No weights in the image**: the 73.32 GiB checkpoint lives on Hugging
  Face and is mounted read-only at `/models`.
- **One command** installs everything: pinned image pull, sha256-verified
  checkpoint download, API key generation and health check.
- **Small image since 1.0.1**: 0.64 GiB compressed / 0.91 GiB extracted,
  one layer (1.0.0: 1.57 GiB / 2.46 GiB over 19 layers).
- **Gateway transport since 1.1.0**: new installations default to
  **HTTP**, with optional **persistent TLS** (SAN self-signed
  certificate, or your own PEM cert/key). Installs migrated from 1.0.1
  keep HTTPS; protocol changes afterwards reload nginx only, never the
  engine.

## Tags

| Tag | Manifest digest | Notes |
|---|---|---|
| `1.1.0` | `sha256:fc94e9e81c81a6a3906c1bd63256b12dd21cff2fdca16af78e6788c4cbd3e777` | stable release (2027-01-01); gateway transport release; pinned by the installer manifest |
| `latest` | same as `1.1.0` | tracks the stable release |
| `1.0.1` | `sha256:cf019a6c869646b275e3193d6a78ab3e2151b27c7b0cb7d528a209d3896c9176` | image-size release (2027-01-01); HTTPS with temporary certificate; not transport-capable |
| `1.0.0` | `sha256:26a87ad6d6062d289cc912d2f6ca162fba80410c1e8f116f7bf5038c8363db05` | first release (2026-12-31); engine identical to 1.0.1 |

```bash
docker pull xcesco/efestoai-h100-qwen4:1.1.0
# pinned by digest (what the installer does):
docker pull xcesco/efestoai-h100-qwen4@sha256:fc94e9e81c81a6a3906c1bd63256b12dd21cff2fdca16af78e6788c4cbd3e777
```

## Quick start (one command)

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
```

The installer creates an installation directory, generates the API key
(shown once; re-print it with `cat secrets/api-key`), downloads the pinned
image and the 78,730,118,632-byte checkpoint (sha256-verified), starts the
container and waits for the engine to become healthy (the first cold model
load takes a few minutes). New installations serve **HTTP** by default;
add `--https` for TLS. From 1.0.1: `install.sh --update` (idempotent;
API key, weights and protocol preserved; container recreated once).

```bash
docker compose ps                          # expect: healthy
curl -fS  http://127.0.0.1:8000/health     # new install (HTTP); use -kfS + https for a migrated 1.0.1
```

Web console: `http://127.0.0.1:8000/ui/` (new installs). With `--https`
the self-signed certificate carries SANs and **persists** at
`secrets/tls/server.crt` (0.64/0.91 GiB image; 1.0.1 regenerated a
temporary certificate at every start).

## Run the image directly

```bash
docker run -d --name efestoai-qwen4 \
  --runtime nvidia \
  -p 8000:8000 \
  --shm-size 2g \
  -v "$PWD/models:/models:ro" \
  -v "$PWD/secrets:/run/secrets:ro" \
  xcesco/efestoai-h100-qwen4:1.1.0
```

- `/models` must contain `qwen.h8` and `tokenizer/` (`tiktoken.model`,
  `tokenizer_config.json`) from
  [EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2](https://huggingface.co/EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2).
- `/run/secrets/api-key` is the 0600 Bearer key file (hot-reloaded;
  rotation needs no restart).
- The installer + `deploy/docker-compose.yml` is the supported path:
  uid/gid mapping, read-only rootfs with tmpfs, healthcheck and log
  rotation.

## Requirements

| Resource | Requirement |
|---|---|
| GPU | NVIDIA H100 (NVL 96 GB, SXM 80 GB or PCIe 80 GB), Hopper `sm_90a` |
| Driver | R580 or newer (CUDA 13; the image ships the CUDA 13.0.2 runtime) |
| Host | x86_64 Linux, Docker Engine + Compose v2, NVIDIA Container Toolkit (`nvidia` runtime) |
| Disk | ~85 GiB free (weights 73.32 GiB + image 0.64 GiB compressed / 0.91 GiB extracted + headroom) |
| RAM | 48 GiB minimum — the 38.15 GiB PLE n-gram table is host-resident (mmap), not in VRAM |
| VRAM | ~47 GiB reserved (weights 36.03 + KV 10.33 + index 0.63); fits 80 GB and 96 GB boards |

## API

OpenAI-compatible, served under the model name `qwen4`:

- `GET /v1/models` and `POST /v1/chat/completions`: streaming (SSE),
  usage accounting, tool calling, image input (`image_url` parts) and
  reasoning (`enable_thinking`).
- Bearer API key on every endpoint; `/health` is unauthenticated.
- Documented 404s: `/v1/completions`, `/v1/messages`, `/v1/responses`
  (Claude Code needs a translating proxy; anything speaking the OpenAI
  API works directly).
- Web console `/ui/`: throughput, memory, cache hits and per-session
  context, plus the EfestoAI live panel (GPU + engine telemetry).

```bash
export EFESTOAI_API_KEY="$(cat secrets/api-key)"
curl -fS http://127.0.0.1:8000/v1/chat/completions \
  -H "Authorization: Bearer $EFESTOAI_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen4","messages":[{"role":"user","content":"Say hello."}],"max_tokens":128}'
```

## Defaults and knobs

Validated baseline: **4 slots**, **1,048,576-token shared KV pool**
(262,144 tokens per session when all slots are busy), **FP8 (E4M3) KV
cache**, **DFlash2 auto**, vision on, reasoning on.

| Env var | Default | Meaning |
|---|---|---|
| `EFESTOAI_PROTOCOL` | http (new installs) | gateway transport: http or https (1.1.0+) |
| `PERENCE_SLOTS` | 4 | concurrent sessions |
| `PERENCE_CAPACITY` | 1048576 | total shared paged-KV pool (tokens) |
| `PERENCE_KV_DTYPE` | fp8 | KV cache dtype (bf16 doubles the pool) |
| `PERENCE_DRAFT` | auto | DFlash2 proposals (0 disables speculation) |
| `PERENCE_EXTRA_ARGS` | — | extra engine flags (escape hatch) |
| `EFESTOAI_MODEL_ALIAS` | qwen4 | served model name |
| `TOKEN_FILE` | /run/secrets/api-key | API key file read by the gateway |

## Performance

Frozen Jetson AI Lab protocol (3 replicates × 50 requests, 0 errors) on
1x H100 NVL 96 GB, driver 580.178.04, with the served configuration
above.

### Campaign `release-1.0.0` (reference)

Output tokens/s (median):

| Workload | C1 | C2 | C4 | C8 |
|---|---:|---:|---:|---:|
| SPEED-Bench · summarization | 679.8 | 964.4 | 1,336.3 | 1,360.0 |
| SPEED-Bench · writing | 574.0 | 827.4 | 1,144.0 | 1,161.2 |
| Throughput prompts | 406.6 | 405.6 | 567.8 | 521.4 |

- TTFT p50 **29–41 ms** at C1–C4; at C8 the 4-slot pool queues
  (661–909 ms) — **C4 is the saturation point**, C8 adds waiting, not
  throughput.
- DFlash2 acceptance: 75–76% (summarization), 66–68%
  (writing/throughput).
- Long context (C1, 64-token outputs): 584 tok/s @32k, 486–492 @131k,
  419–432 @255k; TTFT 19–43 ms.
- Upstream engine reference: 591.4 tok/s on a single reply and 5,271.7
  tok/s across 64 requests on H100 SXM 80 GB
  ([Perence results](https://github.com/PcificLtd/perence)).

### Verification campaign `verify-1.1.0-rc.1` (2027-01-01)

Independent verification of 1.1.0: throughput suite (frozen protocol,
12 units, 0 errors). Output tokens/s (median):

| Load | C1 | C2 | C4 | C8 |
|---|---:|---:|---:|---:|
| 1.0.0 (baseline) | 406.6 | 405.6 | 567.8 | 521.4 |
| 1.1.0 (candidate) | **445.1** | **466.5** | **574.7** | **583.4** |

No regression at any load; candidate TTFT p50 88–90 ms (C1) / 239–243 ms
(C2) / 302–328 ms (C4) / 1261–1272 ms (C8) — improved or within the
1.0.0 range. The engine binary is identical to 1.0.1 apart from
build-id/cubin-table mtimes.

## Image facts

- One container: `container-entrypoint.sh` supervises the engine
  (`perence-h100` on 127.0.0.1:18000, never published), the nginx
  gateway (`:8000`, HTTP or TLS per the protocol file), the API-key
  auth layer, `perence-probe`, `perence-hub`, `PerenceUI` and the live
  telemetry writer. Since 1.1.0 the gateway transport is managed by
  `gateway-transport` (prepare/reload/health): protocol changes reload
  nginx only, the engine is untouched.
- Hardened by default: read-only rootfs + tmpfs, non-root user,
  `no-new-privileges`, `cap_drop: ALL`, `init: true`.
- **1.0.1 size pruning** (carried over): the runtime stage keeps only
  `libcudart`/`libcublas`/`libcublasLt` (the engine's `ldd`-verified
  closure — nothing else in the image uses CUDA) and drops
  `cuda-compat`, headers, CLI tools and docs; a flattened publish stage
  (`FROM scratch`) ships a single registry layer.
- Engine built from
  [Perence `a2c1e654`](https://github.com/PcificLtd/perence) +
  `patches/h100-nvl` 0001 (accept H100 NVL) and 0002 (`--served-name`
  alias), `cargo --release --locked --features hopper`, `TARGET_CPU`
  `x86-64-v3` (portable across x86_64 servers).
- Checkpoint format `PRCH8F01` (H8): FP8 E4M3 target + BF16 residual +
  fp32 scales + PLE n-gram table + integrated DFlash2 drafter + vision
  tower; 81/81 tensors byte-identical to the upstream DFlash2
  publication.

OCI labels: `org.opencontainers.image.title`, `.version` (1.1.0),
`.source`, `.revision` (`90ddd1e…`), `.licenses` (Apache-2.0),
`io.efestoai.perence.upstream-ref`, `io.efestoai.checkpoint.repo`,
`io.efestoai.checkpoint.format`.

## Documentation and links

- [GitHub repository](https://github.com/xcesco/efestoai-h100-qwen4) ·
  [Release 1.1.0](https://github.com/xcesco/efestoai-h100-qwen4/releases/tag/1.1.0) ·
  [Release 1.0.1](https://github.com/xcesco/efestoai-h100-qwen4/releases/tag/1.0.1) ·
  [All tags](https://hub.docker.com/r/xcesco/efestoai-h100-qwen4/tags)
- [Checkpoint on Hugging Face](https://huggingface.co/EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2)
  (pinned revision `7cd460fb…`)
- Docs:
  [architecture](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/docs/architecture.md) ·
  [configuration](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/docs/config.md) ·
  [build from source](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/docs/build-from-source.md) ·
  [checkpoint H8](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/docs/checkpoint-h8.md) ·
  [benchmark history](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/docs/benchmark-history.en.md)

## License

The distribution (scripts, compose, installer, docs) is
[Apache-2.0](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/LICENSE).
The Perence engine is
[MIT](https://github.com/PcificLtd/perence) (c) Pcific Marketplaces Ltd.
The checkpoint derives from Qwen4-35B-A3B and the DFlash2 drafter
(Apache-2.0); checkpoints are subject to their own Hugging Face
licenses.