# Compilazione da sorgente — efestoai-h100-qwen4

La distribuzione pubblica **non** compila nulla: l'installer pulla
l'immagine per digest. Questa guida è per chi lavora sul motore o vuole
ricostruire l'immagine localmente (sviluppo, audit, misure A/B).

## Prerequisiti

- Host **x86_64 Linux** con Docker (compose v2) — la build dell'immagine
  non richiede GPU (i kernel sono compilati per `sm_90a`, non eseguiti).
- Per la build **nativa** del workspace (senza Docker): Rust
  (toolchain pinnata `1.101.0`), CUDA 13 devel, `git`, `make`.
- Submodule inizializzato:

```bash
git clone --recurse-submodules https://github.com/xcesco/efestoai-h100-qwen4.git
cd efestoai-h100-qwen4
git submodule update --init --recursive   # se già clonato
```

## Pin (si muovono insieme)

`scripts/verify-pins.sh` (eseguito anche da `make build` e `make test-ci`)
verifica:

| Pin | Valore | Contro chi |
|---|---|---|
| `upstream/perence` gitlink | `a2c1e654cbb68da42ed0721670a873b5ea37ed44` | `ARG PERENCE_REF` Dockerfile + `engine` nel manifest |
| `patches/h100-nvl/*.patch` | 0001 (accetta H100 NVL), 0002 (`--served-name`) | `git apply --check` sul submodule |
| `MANIFEST_SHA256` (install.sh) | sha256 di `install-manifest.json` | **stesso commit** del re-pin |
| `compose_sha256` (manifest) | sha256 di `deploy/docker-compose.yml` | check-installer |
| `image_digest` (manifest) | `sha256:<64 hex>` | solo dopo il push su Docker Hub |
| `CUDA_*_DIGEST`, `NODE_IMAGE_DIGEST` | `sha256:<64 hex>` | `--remote`: `docker manifest inspect` |

Aggiornamento del pin del submodule: bump del gitlink + `ARG PERENCE_REF`
+ campo `engine` del manifest + re-pin di `MANIFEST_SHA256`, **tutto nello
stesso commit** (altrimenti `verify-pins` resta rosso).

## Build dell'immagine (Docker)

```bash
make doctor          # inventario piattaforma (read-only)
make build           # verify-pins + docker build (OCI metadata dal checkout)
```

Equivalente manuale:

```bash
docker build \
  --build-arg IMAGE_VERSION=1.0.1 \
  --build-arg BUILD_SHA="$(git rev-parse HEAD)" \
  --build-arg BUILD_DATE="$(date -u +%FT%TZ)" \
  --build-arg TARGET_CPU=x86-64-v3 \
  -t xcesco/efestoai-h100-qwen4:runtime .
```

Stage (tutti `--platform=linux/amd64`): **builder** (CUDA devel + Rust,
patch + cargo), **web** (node 22, PerenceUI + patch), **runtime** (CUDA
runtime + nginx + python3 + binari, con pruning CUDA: solo
libcudart/libcublas/libcublasLt) + **publish** (layer singolo
appiattito, è l'immagine pubblicata). Dettagli in
[architecture.md](architecture.md).

### Build nativa del workspace (senza Docker)

Comando comprovato sul nodo di riferimento (nessuna GPU richiesta):

```bash
cd upstream/perence
git apply ../../patches/h100-nvl/*.patch        # o patch -p1 < ...
RUSTFLAGS="-C target-cpu=native" \
LIBRARY_PATH=/usr/local/cuda/lib64/stubs \
cargo build --release --locked -j "$(nproc)" \
  -p perence-h100 --features hopper --bins
cargo build --release --locked -p perence-hub -p perence-probe
```

I binari dipendono da `libcublas.so.13` + `libcudart.so.13` (runtime
image) e `libcuda.so.1` (driver) — `ldd` lo verifica. `make test-engine`
esegue i cargo test nella stage builder (senza GPU).

## TARGET_CPU: `x86-64-v3` (default) vs `native`

Il Dockerfile espone `ARG TARGET_CPU` (default `x86-64-v3`: AVX2/BMI2/FMA
— portabile tra quasi tutti i server x86_64 datacenter). `native`
(`-C target-cpu=native`) abilita le estensioni della CPU di build: sul
nodo di riferimento (Xeon Gold 6548N) può includere AVX-512, ma
l'immagine risultante **non è più portabile** su host senza quelle
estensioni (il distribution brief è H100-only ma non CPU-only).

Misura A/B (stesso albero, stessa immagine base, engine speedbench del
protocollo congelato — C1/C4 × 3 repliche × 50 richieste, in 2048 / out
128, nodo di riferimento; raw in `benchmarks/results/ab-{v3,native}/`):

| Subset | C | `x86-64-v3` (default) | `native` | Δ |
|---|---|---:|---:|---:|
| summarization | 1 | 678.9 tok/s | 679.6 tok/s | +0.10% |
| summarization | 4 | 1336.8 tok/s | 1332.1 tok/s | −0.35% |
| writing | 1 | 570.0 tok/s | 572.3 tok/s | +0.41% |
| writing | 4 | 1141.9 tok/s | 1138.6 tok/s | −0.29% |

**Verdetto (2026-12-31): delta entro il rumore (±0.4%)** — il motore è
GPU-bound e le estensioni CPU non si vedono. Il default resta
**`x86-64-v3`**: stessa throughput, portabilità tra quasi tutti i server
x86_64 datacenter. `native` documentato ma non adottato.

```bash
# A/B manuale (riproducibile)
docker build --build-arg TARGET_CPU=x86-64-v3 -t efestoai-h100-qwen4:v3 .
docker build --build-arg TARGET_CPU=native    -t efestoai-h100-qwen4:native .
EFESTOAI_RUN_ID=ab-v3 SUITES=speedbench CONCURRENCY=1,4 REPLICATES=3 \
  ./scripts/run-benchmark.sh --key-file <key>   # punta al servizio v3
EFESTOAI_RUN_ID=ab-native SUITES=speedbench CONCURRENCY=1,4 REPLICATES=3 \
  ./scripts/run-benchmark.sh --key-file <key>   # punta al servizio native
```

## Comandi operativi

```bash
make help            # lista target
make models          # scarica/verifica checkpoint (sha cache + resume)
make models-check    # verifica sola (size + sha256 + magic PRCH8F01)
make up / down / restart / logs / ps / shell
make test-engine     # cargo test nella stage builder
make test-api / test-security / test-multimodal / test-agentic
make test-installer  # suite install.sh (no GPU/docker)
make test-ci         # gate statico completo (pins, bash -n, shellcheck,
                     # py_compile, pytest, compose config, ghw)
make benchmark / benchmark-status
```

## Test senza GPU (CI)

`make test-ci` è il gate minimo prima di ogni push:

1. `bash -n` su tutti gli script + `shellcheck` (se installato).
2. `py_compile` su tutti i python + `pytest tests/bench` (client
   benchmark su mock SSE server).
3. Validazione JSON dei manifest/workload checksums.
4. `verify-pins.sh` (coerenza pin; senza `--remote`).
5. `tests/github-workflow/run-tests.sh` (protocollo issue, mock `gh`).

I test che toccano il servizio vivo (`test-api`, `test-security`,
`test-multimodal`, `test-agentic`) richiedono il container avviato
(`make up`) e girano attraverso il gateway TLS self-signed.
