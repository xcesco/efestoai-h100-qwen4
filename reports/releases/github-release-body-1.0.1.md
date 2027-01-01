# EfestoAI H100 Qwen4 1.0.1

**EN** · [IT](#italiano)

Image-size release: **same engine, same validated preset, ~59% smaller
image**.

## What changed

- **Image**: `xcesco/efestoai-h100-qwen4:1.0.1` @
  `sha256:cf019a6c869646b275e3193d6a78ab3e2151b27c7b0cb7d528a209d3896c9176`
  (linux/amd64, Hopper sm_90a; **single layer**; 0.64 GiB compressed /
  0.91 GiB extracted — 1.0.0 was 1.57 GiB / 2.46 GiB over 19 layers).
- **Runtime-stage CUDA pruning**: the image keeps only
  `libcudart` / `libcublas` / `libcublasLt` (the engine's `ldd`-verified
  closure; nothing else in the image uses CUDA) and drops
  `cuda-compat`, headers, CLI tools and docs.
- **Flattened publish stage** (`FROM scratch` + `COPY --from=runtime`):
  one registry layer instead of the CUDA base's library layers.
- **Engine binary identical to 1.0.0** (14,001,920 bytes; 66 differ:
  ELF build-id + cubin source-table mtimes from patch application —
  same sources, toolchain and flags). The `release-1.0.0` benchmark
  campaign therefore remains the reference.
- **Re-pinned**: manifest entry + remote digest + disk sizes
  (`min_free` 88 → 85 GiB), `install.sh` checksum and version,
  Makefile default — same commit, `verify-pins.sh` green.

## Install / update

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
# from 1.0.0 (idempotent; API key and settings preserved):
install.sh --update
```

Everything else (API, defaults, requirements) is unchanged from 1.0.0:
4 slots, 1,048,576-token shared KV pool, FP8 KV, DFlash2 auto, vision
on; OpenAI-compatible API with TLS gateway, Bearer key and `/ui/`
console.

Docs: [README](https://github.com/xcesco/efestoai-h100-qwen4) ·
[Release 1.0.0](https://github.com/xcesco/efestoai-h100-qwen4/releases/tag/1.0.0) ·
[Docker Hub](https://hub.docker.com/r/xcesco/efestoai-h100-qwen4)

---

<a id="italiano"></a>

**IT** — release di dimensionamento dell'immagine: **stesso motore,
stesso preset validato, immagine ~59% più piccola**.

- **Immagine**: `xcesco/efestoai-h100-qwen4:1.0.1` @
  `sha256:cf019a6c…` (linux/amd64; **layer singolo**; 0,64 GiB
  compressa / 0,91 GiB estratta — la 1.0.0 era 1,57 / 2,46 su 19
  layer).
- **Pruning CUDA nello stage runtime**: restano solo
  `libcudart`/`libcublas`/`libcublasLt` (chiusura `ldd` del motore;
  nient'altro nell'immagine usa CUDA); via `cuda-compat`, header, CLI
  e docs.
- **Stage publish appiattito** (`FROM scratch` + `COPY --from=runtime`):
  un layer nel registry invece dei layer della base CUDA.
- **Binario del motore identico alla 1.0.0** (14.001.920 byte; 66 byte
  differiti: build-id ELF + mtime nella tabella sorgenti del cubin —
  stessi sorgenti, toolchain e flag): la campagna benchmark
  `release-1.0.0` resta il riferimento.
- **Re-pin**: voce manifest + digest remoto + dimensioni disco
  (`min_free` 88 → 85 GiB), checksum e versione di `install.sh`,
  default del Makefile — stesso commit, `verify-pins.sh` verde.

Installazione/aggiornamento come sopra (da 1.0.0:
`install.sh --update`, idempotente; chiave API e impostazioni
preservate). API, default e requisiti invariati rispetto alla 1.0.0.

Docs: [README.it](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/README.it.md) ·
[Release 1.0.0](https://github.com/xcesco/efestoai-h100-qwen4/releases/tag/1.0.0) ·
[Docker Hub](https://hub.docker.com/r/xcesco/efestoai-h100-qwen4)