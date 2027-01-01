# Release notes — 1.0.1

**EfestoAI H100 Qwen4 1.0.1** — release di dimensionamento dell'immagine:
stesso motore, stesso preset validato, immagine −59% compressa.

Data: 2027-01-01 · Stato: pubblicata (immagine `1.0.1` + `latest` su
Docker Hub; release GitHub `1.0.1`; checklist
[docs/release.md](../../docs/release.md) completata).

## Contenuto

| Campo | Valore |
|---|---|
| Modello | Qwen4-35B-A3B **H8 FP8** + DFlash2 integrato (alias servito `qwen4`) — invariato |
| Motore | Perence `a2c1e654cbb6` + `patches/h100-nvl` 0001/0002 — **binario identico alla 1.0.0** (14.001.920 byte; 66 byte differiti: `.note.gnu.build-id` + mtime nella tabella sorgenti del cubin da applicazione patch; stessi sorgenti, toolchain e flag) |
| Checkpoint | [EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2](https://huggingface.co/EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2) @ `7cd460fbdcea` — invariato (montato `:ro`, fuori dall'immagine) |
| Immagine | `xcesco/efestoai-h100-qwen4:1.0.1` @ `sha256:cf019a6c869646b275e3193d6a78ab3e2151b27c7b0cb7d528a209d3896c9176` (linux/amd64; **layer singolo**; 0,64 GiB compressa / 0,91 GiB estratta — 1.0.0: 1,57 / 2,46, 19 layer) |
| Piattaforma | NVIDIA H100 NVL/SXM/PCIe (Hopper sm_90a), x86_64, driver R580+ (CUDA 13) — invariata |
| Preset validato | 4 slot · capacità KV condivisa 1.048.576 token · KV FP8 · DFlash2 auto · vision on — invariato |
| Disco minimo | 85 GiB totali (pesi 73,32 + immagine 0,64+0,91 + headroom 10; il check installer su filesystem pesi+margine=83 è invariato) |

## Cosa cambia

1. **Pruning CUDA nello stage runtime** (opzione 1 della misura sulla
   1.0.0): restano solo `libcudart.so.13`, `libcublas.so.13`,
   `libcublasLt.so.13` (+ symlink) — chiusura verificata con `ldd` del
   motore; nient'altro nell'immagine usa CUDA (hub/probe/h100-pack:
   zero dipendenze CUDA; nginx/python3/curl/openssl: zero). Via
   `cuda-compat` (mai cablato: `container-entrypoint.sh` sostituisce
   `nvidia_entrypoint.sh` e `libcuda.so.1` arriva dal driver host),
   header, CLI e docs dell'albero CUDA. Directory lib: 1,8 GiB → 569 MB.
2. **Stage publish appiattito** (`FROM scratch` + `COPY --from=runtime
   / /`): un solo layer nel manifesto — senza, il layer grande della
   base CUDA resterebbe referenziato anche dopo il pruning (i whiteout
   non riducono il registry). `--target runtime` resta debuggabile.
3. **Re-pin**: `install-manifest.json` (voce `1.0.1`, `stable: 1.0.1`,
   digest remoto + dimensioni disco) e `MANIFEST_SHA256`/`SCRIPT_VERSION`
   in `install.sh` nello stesso commit; default `IMAGE_VERSION=1.0.1`
   nel Makefile. Tag probe `probe-write-test` rimosso da Docker Hub.

## Verifiche

- `scripts/verify-pins.sh`: 9 ok / 0 fail (locale), 12 ok / 0 fail
  (`--remote`).
- `ldd /opt/perence-h100` nell'immagine 1.0.1: `libcudart.so.13` +
  `libcublas.so.13` + `libcublasLt.so.13` risolte dentro l'immagine
  (`libcuda.so.1` dal driver host a runtime, come prima).
- `bash -n` entrypoint/engine.sh, `py_compile` auth.py/live.py,
  `perence-hub`/`perence-probe`/`h100-pack` senza dipendenze CUDA.
- `nginx -t` fallisce senza `/tls/server.crt` **anche in 1.0.0**
  (certificato generato all'avvio del container): non una regressione.
- Digest remoto: `buildx imagetools inspect` → manifesto v2 single-arch,
  1 layer, 687.073.595 byte compressi; rootfs estratta 979.779.064 byte.
- `make test-ci` e `make test-installer`: verdi (gate senza GPU).
- Rialtest H100: `h100.insiel.it` irraggiungibile alla release; il
  binario del motore è identico alla 1.0.0, quindi la campagna
  `release-1.0.0` (H100 NVL, driver 580.178.04) resta il riferimento
  prestazionale. Lo stack unificato sull'host H100 non è stato toccato.

## Installazione

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
```

Uguale alla 1.0.0 (pull per digest, checkpoint sha256-verified, healthy
check, smoke test). Aggiornamento da 1.0.0: `install.sh --update`
(idempotente; chiave e impostazioni preservate).

## Limitazioni note

Comunque la 1.0.0 (H100-only; `/v1/messages` assente; TLS self-signed
rigenerato a ogni avvio; `EFESTOAI_NODE_ID` letterale), più:

- L'immagine runtime non contiene più header/binari CUDA: per
  ricostruire dal sorgente si usa lo stage **builder** (invariato,
  CUDA devel completa).