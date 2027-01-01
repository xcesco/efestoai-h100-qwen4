<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/efestoai-logo-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/efestoai-logo.png" />
    <img src="docs/assets/efestoai-logo.png" alt="EfestoAI logo" width="224" height="224" />
  </picture>
</p>

# EfestoAI — H100 Qwen4

<p align="center">
  <b>English</b> · <a href="README.it.md">Italiano</a>
</p>

I built **EfestoAI** to make it easy to run **Qwen4-35B-A3B H8 FP8** on
**NVIDIA H100** (NVL, SXM or PCIe). One command downloads the checkpoint
and starts the service in Docker. You don't need to compile the engine.

EfestoAI builds on [Perence](https://github.com/PcificLtd/perence), the
inference engine that runs Qwen4 with **integrated DFlash2 speculative
decoding**. EfestoAI handles configuration, generates an API key and tests
the service. The OpenAI-compatible API supports images, tool calling,
streaming and reasoning, with up to 1,048,576 tokens of shared KV context
(262,144 tokens per session at the default 4 slots).

This is an **H100-only distribution**: linux/amd64 and Hopper `sm_90a`
exclusively. The installer refuses any other host.

[Quick install](#quick-install) · [API and OpenCode](#api-and-opencode) ·
[Build from source](#build-from-source) ·
[Release 1.1.0](https://github.com/xcesco/efestoai-h100-qwen4/releases/tag/1.1.0)

## Performance on H100

The upstream engine published **591.4 tokens/s** writing a single reply on
one H100 SXM 80 GB and **5,271.7 tokens/s across 64 requests**, reaching
READY in **1.364 s** with the prepared model in host memory
([Perence results](https://github.com/PcificLtd/perence)).

Distribution campaign **`release-1.0.0`** (frozen Jetson AI Lab protocol,
3 replicates × 50 requests, 0 errors) on the reference node
(1x H100 NVL 96 GB, driver 580.178.04), served configuration: 4 slots,
1,048,576-token shared KV pool, FP8 KV cache, DFlash2 auto:

| Output tok/s (median) | C1 | C2 | C4 | C8 |
|---|---:|---:|---:|---:|
| SPEED-Bench · summarization | 679.8 | 964.4 | 1,336.3 | 1,360.0 |
| SPEED-Bench · writing | 574.0 | 827.4 | 1,144.0 | 1,161.2 |
| Throughput prompts | 406.6 | 405.6 | 567.8 | 521.4 |

- TTFT p50: **29–41 ms** at C1–C4 (SPEED-Bench); at C8 the 4-slot pool
  queues (661–909 ms) — **C4 is the saturation point**, C8 adds waiting,
  not throughput.
- DFlash2 acceptance (measured phase): **75–76%** summarization,
  **66–68%** writing/throughput.
- Long context (C1, 64-token outputs): **584 tok/s @32k**, 486–492 @131k,
  419–432 @255k; TTFT 19–43 ms.

<details>
<summary>How we measured performance</summary>

Frozen protocol (NVIDIA genai-benchmarking methodology): SPEED-Bench +
throughput + long-context workloads with frozen checksums, seed 42,
temperature 0, usage-token accounting, warmup excluded, medians of 3
replicates. Raw results: [`benchmarks/results/release-1.0.0/`](benchmarks/results/release-1.0.0/).
The 2026-12-31 reference run on the unified stack (C1 662.9 / C2 1,044.4 /
C4 1,472.6 total tok/s, acceptance 72–73%) is kept in
[Benchmark history](docs/benchmark-history.en.md) — the campaign matches
or exceeds it per workload.

[Protocol](benchmarks/protocol/README.en.md) · [Workloads](benchmarks/workloads/README.en.md) ·
[Benchmark history](docs/benchmark-history.en.md)

</details>

## Disk and memory

Allow **about 84 GiB of free disk space** for installation (73.32 GiB of
weights plus headroom; the installer enforces it). Model weights are
downloaded separately from the Docker image and mounted read-only.

| Resource | Footprint |
|---|---:|
| [Docker image](install-manifest.json) | 0.64 GiB compressed / 0.91 GiB extracted (1.1.0, single layer; pinned in the manifest) |
| [Model weights on disk](install-manifest.json) | 73.32 GiB |
| GPU memory reserved (4 slots, 1M shared KV, FP8) | **47 GiB** (weights 36.03 + KV 10.33 + index 0.63) |
| Host RAM | **48 GiB minimum** — the PLE n-gram table (38.15 GiB) is host-resident (mmap), not copied to VRAM |

47 GiB fits H100 NVL 96 GB and 80 GB SXM/PCIe boards. Each slot supports
one concurrent session; the KV pool is shared, so with all slots busy each
session gets 262,144 tokens of context.

## Quick install

### Requirements

- An **NVIDIA H100** (NVL 96 GB, SXM 80 GB or PCIe 80 GB) with driver
  **R580 or newer** (CUDA 13), on **x86_64 Linux**.
- **Docker Engine** running and accessible to your user, with **Docker
  Compose v2**.
- **NVIDIA Container Toolkit** with the `nvidia` runtime registered in
  Docker.
- **About 84 GiB of free disk space** and **48 GiB of RAM**.
- Access to GitHub, Docker Hub and Hugging Face to download the installer,
  image and models.

<details>
<summary>Check Docker and the NVIDIA runtime before installing</summary>

Run these commands on the H100 host as the user who will run the
installer.

```bash
docker compose version
docker info --format '{{range $name, $_ := .Runtimes}}{{println $name}}{{end}}'
```

The first command should print the Compose version. The second should list
`nvidia` among the available runtimes. If it's missing, configure NVIDIA
Container Toolkit for Docker before proceeding.

The [installer](install.sh) also uses `curl`, `openssl`, `sha256sum`,
`awk`, `sed`, `grep` and either `jq` or Python 3. No compilers, no
PyTorch, no Hugging Face CLI: the image is pulled by digest and the
weights are fetched with plain curl.

</details>

### Start the service

**Network access.** Stable 1.1.0 defaults new installations to HTTP, with
optional persistent TLS (SAN self-signed certificate, or your own PEM
certificate/key). Installs migrated from 1.0.1 keep HTTPS. HTTP does not
encrypt API keys or prompts: use it only on a trusted isolated network,
or choose HTTPS. For local-only access, bind to `127.0.0.1`.

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
```

The installer offers to create `efestoai-h100-qwen4` in the current
directory, generates the API key (shown once), downloads the pinned image
and checkpoint (78,730,118,632 bytes, sha256-verified), starts the
container and waits for the engine to become healthy (the cold model load
takes a few minutes the first time).

**Open the installation directory** before running the remaining commands.
If you chose a different port, replace `8000` throughout the examples.

```bash
docker compose ps
curl -kfS https://127.0.0.1:8000/health
```

Check that the container is `healthy` and `/health` answers. If startup
fails, run `docker compose logs --tail 50`.

<details>
<summary>Default settings</summary>

| Installer setting | Default |
|---|---|
| Container / Compose project | `efestoai-qwen4` |
| Bind / port | `0.0.0.0:8000` (TLS) |
| Model alias | `qwen4` |
| Concurrent sessions (slots) | 4 |
| Shared KV capacity | 1,048,576 tokens (262,144 per slot) |
| KV cache | FP8 (E4M3) |
| Main model | Qwen4-35B-A3B **H8 FP8** |
| Drafter | **DFlash2** (integrated in the checkpoint, auto) |
| Vision | enabled |
| Reasoning | enabled (`enable_thinking`) |

[Configuration guide](docs/config.md) · [Checkpoint format](docs/checkpoint-h8.md)

</details>

## API and OpenCode

The installer displays a newly generated key once. To view it again, run
`cat secrets/api-key`. Keep it private. To test the APIs on the host, load
the key in your current shell without printing it.

```bash
export EFESTOAI_API_KEY="$(cat secrets/api-key)"
```

The examples use the default model alias `qwen4` and the self-signed
certificate (`-k`). From another computer on your LAN, replace `127.0.0.1`
with the host's address.

### OpenAI-compatible Chat Completions

```bash
curl -kfS https://127.0.0.1:8000/v1/chat/completions \
  -H "Authorization: Bearer $EFESTOAI_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen4","messages":[{"role":"user","content":"Say hello."}],"max_tokens":128}'
```

Streaming, usage accounting, tool calling, image input (`image_url` parts)
and reasoning (`enable_thinking`) are all served by the same endpoint —
see [scripts/test-api.sh](scripts/test-api.sh),
[scripts/test-multimodal.sh](scripts/test-multimodal.sh) and
[scripts/test-agentic.sh](scripts/test-agentic.sh) for tested examples.

### OpenCode

```json
{
  "provider": {
    "my-h100": {
      "npm": "@ai-sdk/openai-compatible",
      "options": {
        "baseURL": "https://127.0.0.1:8000/v1",
        "apiKey": "{env:EFESTOAI_API_KEY}"
      },
      "models": { "qwen4": { "name": "qwen4" } }
    }
  }
}
```

**Anthropic Messages** (`/v1/messages`) is not provided by the engine —
it answers 404 (documented). Claude Code therefore needs a translating
proxy; anything speaking the OpenAI API (OpenCode, curl, the SDKs) works
directly. `/v1/completions` and `/v1/responses` are 404 as well.

## Web console

Open the console at `https://127.0.0.1:8000/ui/` (accept the
self-signed certificate warning) to monitor throughput, memory, cache hits
and context usage per session. The EfestoAI live panel shows GPU and
engine telemetry.

The health endpoint `https://127.0.0.1:8000/health` is unauthenticated
(liveness probes).

## Updates and configuration

From the installation directory, run the command you need.

```bash
# Update to the latest stable release (keeps key + weights)
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash -s -- --dir "$PWD" --update

# Change the port, slots, capacity or KV dtype
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash -s -- --dir "$PWD" --configure

# Rotate the API key
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash -s -- --dir "$PWD" --rotate-token
```

Updates keep the API key and reuse unchanged model files (sha256 cache +
resume). Reinstalling is idempotent; a failed update restores the previous
configuration. `--check` reports the installed state; `--dry-run` prints
the plan without touching anything.

## HTTP and HTTPS

These commands require a transport-capable image
(`gateway_transport_version=1`): 1.1.0 and later. Legacy 1.0.1 keeps
HTTPS with its pinned legacy compose; the first migration recreates the
container once (API key and weights preserved).

From the installation directory, download the installer:

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh -o install.sh

# First migration from 1.0.1: retain key and weights, recreate container once
bash install.sh --dir "$PWD" --update --http

# Subsequent protocol changes: reload nginx only
bash install.sh --dir "$PWD" --reconfigure --http
bash install.sh --dir "$PWD" --reconfigure --https --tls-hostname h100.example.org

# Your own certificate and key (PEM, unencrypted private key)
bash install.sh --dir "$PWD" --reconfigure --https --tls-cert /path/fullchain.pem --tls-key /path/privkey.pem
```

New compatible installations default to HTTP; add `--https` to opt in to
TLS. Updates without a protocol flag retain the existing protocol. The
self-signed certificate includes SANs and persists at
`secrets/tls/server.crt`; trust it in the client trust store and use a
name matching its SAN. Keep `secrets/tls/server.key` private.
A failed reload or verification restores the previous configuration.

For HTTP use `http://h100.example.org:8000/v1` in OpenCode and
`http://h100.example.org:8000/ui/` in a browser. Claude Code still needs
an Anthropic-to-OpenAI translating proxy. See [configuration](docs/config.md)
for TLS-terminating reverse proxies.

## Build from source

To work on the engine, install Git and Make as well. The `master` branch
may include changes made since the stable release.

```bash
git clone --recurse-submodules https://github.com/xcesco/efestoai-h100-qwen4.git
cd efestoai-h100-qwen4
cp .env.example .env
chmod 600 .env
make doctor
make build
make models
make models-check
make up
make logs
```

Generate a key with `openssl rand -hex 32` into `secrets/api-key` (0600)
before `make up`. The source build listens on the port and bind from
`.env` (defaults `0.0.0.0:8000`).

Use `make down` to stop the service and `make help` to list the tests
(`make test-ci` runs the full static gate without a GPU).

<details>
<summary>Build options</summary>

The image is built in three stages (CUDA devel builder with a pinned Rust
toolchain, Node web builder, CUDA runtime) — every stage pinned to
linux/amd64, base images digest-pinned, engine built with
`cargo --release --locked --features hopper`. `TARGET_CPU` defaults to
`x86-64-v3` (portable across x86_64 servers); `native` squeezes more out
of the reference Xeon at the cost of portability — see the A/B measurement
in [docs/build-from-source.md](docs/build-from-source.md). cuBLAS stays
dynamically linked (the CUDA 13.0.2 runtime base); the Thor/sm110
static+nvprune layout is Hopper-irrelevant and not adopted.

[Architecture](docs/architecture.md) · [Pins](scripts/verify-pins.sh) ·
[Dockerfile](Dockerfile)

</details>

## Models

- [EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2](https://huggingface.co/EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2)
  — the H8 FP8 checkpoint with the DFlash2 drafter integrated
  (81/81 tensors byte-identical to the upstream DFlash2 publication).
- Tokenizer: `tiktoken.model` + `tokenizer_config.json` from
  [Qwen/Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B),
  pinned revision.

Model files are downloaded separately from the Docker image (never baked
in). Pinned revision, per-file sizes and sha256 are in
[install-manifest.json](install-manifest.json); the format details are in
[docs/checkpoint-h8.md](docs/checkpoint-h8.md).

## Documentation

- [Release notes](reports/releases/) · [Release guide](docs/release.md)
- [Architecture](docs/architecture.md) · [Configuration](docs/config.md) ·
  [Build from source](docs/build-from-source.md) ·
  [Checkpoint H8](docs/checkpoint-h8.md)
- [Installer](install.sh) · [Docker image](https://hub.docker.com/r/xcesco/efestoai-h100-qwen4/tags)
- [Benchmark history](docs/benchmark-history.en.md) ·
  [Benchmark protocol](benchmarks/protocol/README.en.md)

<details>
<summary>Operating rules and GitHub workflow</summary>

- [AGENTS.md](AGENTS.md) — operating rules ·
  [GitHub agentic workflow (Italian)](docs/github-workflow.md) ·
  [Italian documentation](README.it.md) ·
  [Hugging Face publication notes](docs/huggingface-publication.md)

</details>

## License and acknowledgments

The distribution (scripts, compose, installer, docs) is
[Apache-2.0](LICENSE). The [Perence submodule](upstream/perence) is
[MIT](https://github.com/PcificLtd/perence) (c) Pcific Marketplaces Ltd.
The checkpoint derives from Qwen4-35B-A3B and the DFlash2 drafter
(Apache-2.0); checkpoints are subject to their own Hugging Face licenses.
H100-specific engine changes are kept as minimal patches in
[patches/h100-nvl](patches/h100-nvl).
