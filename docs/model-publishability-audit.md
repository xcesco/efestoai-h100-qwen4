# Audit di pubblicabilità — Qwen4-35B-A3B (formato H8) su NVIDIA H100

Data: 2026-12-31 · Macchina: `insielgpu01` (`ssh insiel@h100.insiel.it`) · Modo: **non distruttivo**
(solo letture; un `h100-pack --verify` e un `sha256sum`, entrambi read-only; nessun container
toccolato, nessun caricamento GPU aggiuntivo, nessuna conversione, nessun upload).

---

## 1. Sintesi esecutiva

`qwen.h8` è un **singolo file da 78.725.283.840 byte (73,32 GiB)**, contenitore proprietario
`PRCH8F01` ("RAGE Package Format", variante FP8) prodotto da `h100-pack` a partire dai pesi
BF16 originali. Contiene **tutti i pesi necessari al runtime Perence**: modello target
(quantizzato FP8 E4M3 con scale per riga), tutti i tensori BF16 residui (embedding, norm,
router, tower vision), la **tabella PLE n-gram da 38,15 GiB**, i **metadati PLE**, le **scale
F32** e il **drafter DFlash2 completo (81 tensori BF16, byte-identici all'originale)**.

Dipendenze residue: **solo 2 file del tokenizer** (`tiktoken.model` + `tokenizer_config.json`,
4,83 MB totali) dalla directory BF16 originale; la directory `dflash/` e i 33 shard Safetensors
**non servono più al runtime**. Il digest del payload è **verificato** (`--verify`: OK) e lo
SHA-256 dell'intero file è stato calcolato ( Sezione 14).

Il formato è **nativamente pubblicabile su Hugging Face** come singolo file LFS: nessuna
riconversione in Safetensors è necessaria. Entrambi i sorgenti sono **Apache-2.0**, quindi la
redistribuzione dei pesi derivati è consentita con attribuzione.

**Classificazione: READY** (con le condizioni esplicitate in §9 e §12: autorizzazione
aziendale non verificabile da questa macchina e portabilità del binario verificata solo
staticamente).

---

## 2. Configurazione attualmente utilizzata su H100

| Voce | Valore | Evidenza |
|---|---|---|
| GPU | NVIDIA H100 NVL, 95.830 MiB (54.195 MiB in uso, 0% util al momento del rilievo) | `nvidia-smi` |
| Host CPU | Intel Xeon Gold 6548N, x86-64, 64 thread; RAM 503 GB (442 GB buff/cache) | `lscpu`, `free` |
| Motore | Perence `perence-h100`, crate Rust `perence-a100` feature `hopper`/`native` | `crates/perence-h100/Cargo.toml` |
| Revisione sorgenti | `a2c1e654cbb68da42ed0721670a873b5ea37ed44` (repo `PcificLtd/perence`, PR #25 `feat/qwen4-h100-fp8` mergeata) | `git log`, log di build |
| Binario | `build/target/release/perence-h100`, ELF x86-64 PIE, 13.994.240 B, mtime 2026-12-31 08:02, stripped; link dinamico a `libcudart.so.13`, `libcublas.so.13`, `libcuda.so.1`; SASS **sm_90a** statico (`libhopper.a` da nvcc 13.0.88, artefatti `engine.o`/`engine.sass` in OUT_DIR) | `file`, `ldd`, `build/target/release/build/perence-h100/*/out/` |
| Build | `RUSTFLAGS=-C target-cpu=native cargo build --release --locked -p perence-h100 --features hopper --bins` inside `efestoai/perence-builder:cuda13.0.2` (CUDA 13.0.2-devel, rustc 1.101.0) | `build-perence-h100.sh`, log `build-20261231-090130.log` |
| Container | `efestoai-h100-unified-engine-1` (progetto compose `efestoai-h100-unified`), image `nvidia/cuda:13.0.2-runtime-ubuntu22.04`, digest `sha256:a8e6f18fdf65a26d3815a999a3b7fd0aa14f244db6827af304cf2aa5e9a4817b`; rootfs read-only, `cap_drop: ALL`, no-new-privileges | `docker inspect` |
| Mount engine | `../build/target/release/perence-h100 → /opt/perence-h100:ro`; `PERENCE_MODEL_DIR (/data-raid0/models/perence/qwen4-35b-a3b) → /models:ro`; `engine.sh → /engine.sh:ro`; `./events → /events` | `docker inspect .Mounts`, `unified/compose.yaml` |
| Comando | `/opt/perence-h100 /models/qwen.h8 /models/qwen --host 127.0.0.1 --port 18000 --slots 4 --capacity 1048576 --kv-dtype fp8 --timings` (wrapper `engine.sh` con capture stderr→events) | `docker inspect .Config.Cmd` |
| Nome modello servito | `Qwen4-35B-A3B-FP8` (gateway nginx `:8000/v1`, token Bearer) | `unified/README.md`, README crate |
| Parametri runtime | slots=4, capacity=1.048.576 posizioni token condivise, chunk=8192, active_chunk=auto, **draft=auto** (3–7 token), shortlist=65.812, **graphs=true**, kv=**FP8E4M3**, format=**Fp8**, local_cpus=64 | riga `ready_s=` nei log engine |
| Avvio | `ready_s=3.782218`; `device_bytes=38.685.858.008` (36,03 GiB su card), `kv_reserved=11.089.739.776` (10,33 GiB), `index_reserved=681.574.400` | log engine |
| Pesi su host | tabella PLE 40,96 GB **mappa/host-resident** (non in VRAM; confermata dal README crate: "a 40.96 GB table of word fragments stays on the host") | README `perence-a100`, `weights.rs` |
| Modello originale | `Qwen/Qwen4-35B-A3B` revisione **`c93e56b88723044caa5fb44d752795e41f7a0cc8`** (snapshot locale `qwen/`, 33 shard + tokenizer custom, `transformers_version 5.26.0.dev0`) | `.cache/huggingface/download/*.metadata`, README crate H100 |
| Drafter | `RadixArk/Qwen4-35B-A3B-Dflash2` revisione **`162f0a55c9d0649a91eaf7d4514df15f6c5c95c8`** (DFlash2, 395.158.784 param, 81 tensori BF16, sliding window 2048, block 8, selector rank 256/top-k 16, target layers [19,23,27,31,35]) | `dflash/config.json`, `dflash/README.md`, metadata cache |
| Quantizzazione pesi | **FP8 E4M3 per-riga** (331 matrici) + BF16 residui; **KV cache FP8 E4M3** (opzione `--kv-dtype bf16`); router/norm/stato ricorrente in precisione alta; accumulation F32 (QGMMA `F32.E4M3.E4M3`) | `weights.rs`, `sm90.rs`, README crate |
| Backend | CUDA C++ custom (`perence-a100/kernels/*.{cu,cuh}` → SASS sm_90a statico), cuBLAS per GEMM ViT, CUDA Graph, NVJPEG hardware, drafter DFlash2 inside l'immagine | `build.rs`, `device.rs`, `vision.cuh` |
| Vision | servita dal runtime: `model.visual.*` (333 tensori BF16) dentro `qwen.h8`, letti dal kernel C++ (`vision.cuh`), input immagini via `resolve_image_input`/`expand_image_pad_tokens` | `qwen4_vision.rs`, `request.rs`, `vision.cuh:416` |

---

## 3. Identificazione della directory (file) dei pesi convertiti

Percorso verificato: **`/data-raid0/models/perence/qwen4-35b-a3b/qwen.h8`** — *singolo file
regular*, non directory (78.725.283.840 B). Nel container: `/models/qwen.h8` (bind mount della
directory genitore `qwen4-35b-a3b → /models:ro`).

Struttura interna del formato (da `crates/perence-a100/src/weights.rs`, confermato sul byte):

```
offset 0    : magic 8 B  "PRCH8F01"            (Format::Fp8; Int8 sarebbe "PRCA8I01")
offset 8    : u64 LE     lunghezza header JSON (221.713 B)
offset 16   : 32 B       SHA-256 dell'header JSON
offset 48   : header JSON  {"tensors": {nome → {offset, shape, bytes, kind}}, "digest": [u8;32]}
             ... zero-padding ...
offset 2 MiB: DATA_START = payload continuo dei tensori
             (allineamento 256 B per tensore, 4096 B per la tabella PLE;
              la tabella PLE è l'ULTIMO tensore: offset+bytes == size del payload)
fine file   : 2 MiB + size payload = 78.725.283.840 B (nessun trailer)
```

- `kind` dei tensori: `E4M3` (FP8), `BF16`, `F32` (scale), `I64` (metadati PLE).
- `digest` header: SHA-256 "Merkle" del payload (hash SHA-256 per blocco da 8 MiB, poi
  SHA-256 dei digest concatenati) — ricalcolabile con `h100-pack --verify`.
- 1.720 tensori totali; offset verificati contro `validate()` (allineamenti, byte count,
  coppie E4M3↔scale F32, geometria PLE).

Dipendenze esterne del file: **nessuna** (nessun symlink, nessun riferimento assoluto dentro il
formato). Le dipendenze del *runtime* sono esterne alla directory modello: binario engine
(bind mount), `engine.sh`, directory `events/`, `secrets/token` (stack unificato) — tutti
fuori da `qwen4-35b-a3b/`.

---

## 4. Dimensioni degli artefatti

| Artefatto | Byte | GiB | Note |
|---|---:|---:|---|
| `qwen.h8` | 78.725.283.840 | 73,32 | checkpoint completo (payload 78.723.186.688 B + header 2 MiB) |
| `qwen/` (BF16 originale) | 113.675.757.165 | 105,87 | 33 shard + tokenizer + codice custom; **non più necessario al runtime** tranne 2 file tokenizer |
| `dflash/` (drafter) | 790.346.506 | 0,74 | **ridondante al runtime** (draft dentro `qwen.h8`, byte-identico) |
| VRAM weights (`device_bytes`) | 38.685.858.008 | 36,03 |+E4M3+scale+BF16 non-PLE |
| KV reserved | 11.089.739.776 | 10,33 | FP8 E4M3, capacity 1.048.576 |
| Index reserved | 681.574.400 | 0,63 | |
| Tabella PLE (host) | 40.960.917.504 | 38,15 | mmap/host-resident; RAM host consigliata ≥ ~48 GB liberi |

Ripartizione esatta del payload `qwen.h8` (1.720 tensori):

| Categoria | Kind | N° tensori | Byte | GiB |
|---|---|---:|---:|---:|
| Proiezioni target (experts, attn, shared expert, linear attn) | E4M3 | 330 | 33.617.346.560 | 31,309 |
| `lm_head.weight` | E4M3 | 1 | 508.559.360 | 0,474 |
| Scale per-riga (`.scale`) | F32 | 331 | 129.484.800 | 0,121 |
| Tabella PLE n-gram (`…ple_embedding.ngram_embedding.weight` [160.003.584, 128]) | BF16 | 1 | 40.960.917.504 | 38,148 |
| Metadati PLE (`layer_multipliers`[3], `ngram_heads_offsets`[16], `ngram_heads_vocab_sizes`[16]) | I64 | 3 | 280 | ~0 |
| `embed_tokens.weight` [248.320, 2.048] | BF16 | 1 | 1.017.118.720 | 0,947 |
| Drafter DFlash2 (`draft.*`) | BF16 | 81 | 790.317.568 | 0,736 |
| Tower vision (`model.visual.*`) | BF16 | 333 | 893.142.496 | 0,832 |
| Norm | BF16 | 154 | 1.399.296 | 0,001 |
| Altro linguistico (router/gate, conv, bias, stati) | BF16 | 485 | 804.884.224 | 0,750 |
| **Totale payload** | | **1.720** | **78.723.170.808** | **73,317** |

---

## 5. Formato effettivo della quantizzazione

Da `weights.rs` (packer `Format::Fp8`) e verificato sui tensori:

1. **Chi viene quantizzato** — solo le matrici "projection" del target (`lm_head.weight` e, per
   ogni layer, `mlp.experts.gate_up_proj`, `mlp.experts.down_proj`,
   `mlp.shared_expert.{gate,up,down}_proj.weight`, `self_attn.{q,k,v,o}_proj.weight`,
   `linear_attn.{in_proj_qkv,in_proj_z,out_proj}.weight`): **331 tensori E4M3**.
2. **Come** — **FP8 E4M3 con scale simmetriche per riga di output**: per ogni riga si calcola
   `peak = max|w|` (BF16), `scale = max(peak / FP8_E4M3_MAX, 1 ulp)`, ogni valore viene
   encodeato come `encode_fp8_e4m3(w / scale)`. Una scale F32 per riga, salvata come tensore
   `.scale` accoppiato 1:1 (verificato: 331↔331, shape `[bytes/ultima_dim]`, es.
   `experts.gate_up_proj.scale [262.144]` = 256 expert × 1024 righe,
   `lm_head.weight.scale [248.320]` = vocabolario).
3. **Cosa resta BF16** — tutto il resto: embedding, norm, router/gate, stati, **tower vision
   (333 tensori)**, **drafter DFlash2 (81 tensori)** e la **tabella PLE** (38,15 GiB). Il
   packer valida che nessun non-projection sia I8/E4M3.
4. **MTP escluso** — i tensori categoria `Mtp` del sorgente vengono saltati
   (`TensorCategory::Mtp`): il draft DFlash2 sostituisce l'MTP multi-token prediction.
5. **PLE ricomposta** — i 128 shard sorgente (`…ngram_embedding.shard_N.weight`) vengono
   ricomposti in un unico tensore `[160.003.584, 128]`, allineato a 4096 B e posto in coda al
   file (vincolo verificato da `validate()`).
6. **Precisioni a runtime** — accumulation F32 nelle QGMMA E4M3 (`sm90.rs` verifica
   `QGMMA.64x*.F32.E4M3.E4M3`, `HGMMA…F32.BF16`); router/norm/stato ricorrente in precisione
   alta; **KV cache FP8 E4M3** (`--kv-dtype fp8`, default del formato Fp8; `bf16` opzionale).
7. **Digest** — SHA-256 dell'header JSON + digest Merkle del payload (blocchi 8 MiB).

---

## 6. Esito delle verifiche di integrità

| Verifica | Metodo | Esito |
|---|---|---|
| Magic + lunghezza header + checksum JSON | parse statico header (offset 0/8/16/48) | ✅ JSON 221.713 B a offset 48, magic `PRCH8F01` |
| Coerenza offset/allineamenti/byte count | `validate()` ripercorso + script Python | ✅ 1.720 tensori, allineamenti 256/4096 B OK |
| Coppie E4M3 ↔ scale F32 | controllo 1:1 + shape | ✅ 331↔331 |
| Tabella PLE: geometria, allineamento, ultima posizione | `validate()` | ✅ `[160.003.584,128]`, offset multiplo 4096, `offset+bytes == size` |
| **Digest payload** | `h100-pack --verify qwen.h8` (eseguito, nice -15) | ✅ **"completed in 3.614s"** (user 58,5 s, 32 thread) — nessun error |
| Drafter vs `dflash/model.safetensors` | confronto byte-per-byte degli 81 tensori | ✅ **81/81 byte-identici** |
| SHA-256 dell'intero file | `sha256sum` (3m26s) | `46f17c5aeabe6b15f25a3e13b814420a302073cac2a71a68c0d7083ca37951d9` |
| Completezza componenti MoE | nomi tensori (256 expert × 40 layer, gate_up/down, shared expert) | ✅ presenti |
| Completezza multimodale | 333 `model.visual.*` presenti; kernel `vision.cuh` li legge dall'immagine | ✅ |
| Tokenizer/chat template | `Qwen4Tokenizer::from_dir` legge solo `tiktoken.model` + `tokenizer_config.json`; template di chat **built-in** (`Qwen4ChatEncoder`, `<\|im_start\|>`) | ✅ (vedi §10) |
| Caricamento diretto dal motore | engine in esecuzione su `qwen.h8` + dir tokenizer; `ready_s=3.78` | ✅ |
| Classi Python/patch proprietarie | nessuna: engine Rust+CUDA; i `.py` del sorgente servono solo a transformers | ✅ non necessari |
| `--audit` (errore di riconversione per layer) | disponibile, **non eseguito** (rileggerebbe ~110 GB sorgente) | ⚠️ non eseguito |
| Portabilità mediante esecuzione su seconda H100 | **non eseguita** (solo analisi statica) | ⚠️ non eseguita |

---

## 7. Compatibilità con altre H100

**I pesi (`qwen.h8`)** — dati puri, arch-agnostic:
- Nessun layout specifico di GPU oltre all'allineamento 256/4096 B e all'ordine dei tensori
  (validato al load). Funziona su **H100 SXM, NVL e PCIe** (tutte GH100/sm_90; il motore
  target `sm_90a` copre l'intera famiglia Hopper).
- **Nessuna dipendenza da Tensor Parallelism**: motore single-GPU, file non sharded per GPU.
- **Nessuna ricompilazione kernel sulla macchina di destinazione**: il SASS sm_90a è statico
  nel binario (`libhopper.a`); il driver non JITta nulla per il motore principale (la
  riscrittura PTX `.target` in `qwen4-kernels` serve altre varianti, es. Blackwell sm_121).
- **CUDA Graph**: registrati a runtime (`graphs=true`), non persistiti → nessuna dipendenza.
- Dipendenze *runtime* (non dei pesi): driver host compatibile **CUDA 13** (branche R580+),
  `libcudart.so.13`/`libcublas.so.13` (fornite dal container
  `nvidia/cuda:13.0.2-runtime-ubuntu22.04`, digest `sha256:a8e6f18f…`), **~41 GB di RAM host**
  per la tabella PLE (mappa host-resident; la macchina attuale ne ha 503 GB con 442 GB cache).

**Il binario engine** — portabilità condicionata:
- ELF x86-64 PIE compilato con `RUSTFLAGS=-C target-cpu=native` su **Xeon Gold 6548N**: su
  un'altra H100 con CPU x86-64 compatibile va bene; con baseline ISA diversa/più vecchia
  **ricompilare** (build intera: ~39 s + nvcc, come da `build-perence-h100.sh`).
- Versione engine: legata alla revisione git `a2c1e65…` e al formato `PRCH8F01` (un futuro
  cambio di formato richiede repaint del file).

**Classificazione (prompt principale §4): B** — checkpoint autonomo ma utilizzabile con uno
specifico motore di inferenza (Perence `perence-h100`, formato `PRCH8F01`): i pesi sono
completi e portabili, ma il caricamento diretto richiede l'engine Perence + i 2 file
tokenizer; il file non è Safetensors standard e non è caricabile da transformers/vLLM senza
conversione.

---

## 8. Dipendenze dal motore di inferenza

| Dipendenza | Dettaglio |
|---|---|
| Engine | `perence-h100` (crate `perence-a100` feature `native`/`hopper`), revisione `a2c1e65…`; accetta `IMAGE TOKENIZER_DIR` come argomenti posizionali |
| Formato | `PRCH8F01` (Format::Fp8); `Format::open` valida magic, checksum header, layout tensori |
| Directory tokenizer | **obbligatoria**: `tiktoken.model` (4.827.458 B) + `tokenizer_config.json` (7.334 B) via `Qwen4Tokenizer::from_dir` |
| Drafter | inside `qwen.h8` (`draft.*`, draft=auto) → `dflash/` **non** richiesto al runtime |
| Chat template | built-in (`Qwen4ChatEncoder` in `qwen4_chat.rs`); `tokenizer-compat/chat_template.jinja` solo per tool HF |
| KV cache | FP8 E4M3 di default con formato Fp8; `--kv-dtype bf16` disponibile |
| Resume/prefix cache | `--resume-dir` + `--resume-key` (vault AES-GCM, 32 byte casuali), richiesto solo con format Fp8 e prefixes>0 |
| CUDA | driver R580+ (CUDA 13); runtime libs nel container; SASS sm_90a statico |
| RAM host | ≥ ~41 GB per tabella PLE (consigliato margine) |

---

## 9. Licenze e autorizzazioni

| Artefatto | Licenza | Ridistribuzione |
|---|---|---|
| `qwen/` (Qwen4-35B-A3B) | **Apache-2.0** (file LICENSE, 11.544 B) | ✅ derivati ridistribuibili con conservazione notice |
| `dflash/` (DFlash2 draft) | **Apache-2.0** (front-matter README + LICENSE) | ✅ |
| `qwen.h8` (derivato da entrambi) | derivato Apache-2.0 ×2 | ✅ includere LICENSE/NOTICE di entrambi i sorgenti + attribuzione |
| Perence (engine) | MIT (workspace `Cargo.toml`) | riguarda il codice, non i pesi |

- **Nessun dato aziendale/segreto dentro `qwen.h8`** (solo pesi+metadati). I segreti dello
  stack (`.env`: `HF_TOKEN`, `VLLM_API_KEY`; `unified/secrets/token`, cert) stanno fuori dal
  repository modello e non vengono pubblicati.
- **Autorizzazione alla pubblicazione**: non verificabile da questa macchina (decisione
  aziendale/proprietà del repo EfestoAI). Da indicare come condizione.
- Il drafter DFlash2 è un adapter del base model (`base_model_relation: adapter`,
  `base_model: Qwen/Qwen4-35B-A3B`): nella model card va citato con la sua revisione
  `162f0a55…` e la sua licenza.

---

## 10. Manifest dei file pubblicabili

Repository HF suggerito (famiglia EfestoAI, nome servito già in uso: `Qwen4-35B-A3B-FP8`):
**`EfestoAI/Qwen4-35B-A3B-FP8-H8`** (proposta — da confermare).

### Obbligatori

| Percorso relativo | Dimensione | Funzione | Provenienza |
|---|---:|---|---|
| `qwen.h8` | 78.725.283.840 B (73,32 GiB) | checkpoint nativo completo (pesi FP8+BF16, scale, PLE+metadati, draft DFlash2) | derivato: `Qwen/Qwen4-35B-A3B@c93e56b8` + `RadixArk/Qwen4-35B-A3B-Dflash2@162f0a55` via `h100-pack` |
| `tokenizer/tiktoken.model` | 4.827.458 B | vocabolario BPE (unico source del tokenizer a runtime) | `Qwen/Qwen4-35B-A3B@c93e56b8` |
| `tokenizer/tokenizer_config.json` | 7.334 B | special/added tokens decoder | `Qwen/Qwen4-35B-A3B@c93e56b8` |
| `LICENSE` | 11.544 B | Apache-2.0 (riferimento a entrambi i sorgenti) | Qwen4-35B-A3B |
| `.gitattributes` | ~100 B | `qwen.h8 filter=lfs` (LFS tracking) | nuovo |
| `README.md` (model card) | ~3–5 KB | provenienza, revisioni, digest, istruzione d'uso | nuovo |

**Totale repository stimato: ≈ 78,73 GB** (dominato dal singolo file LFS; il limite file-by-file
di HF LFS lo supporta senza spezzarlo).

Nota: i 2 file tokenizer possono stare in `tokenizer/` oppure nella radice; il motore accetta
qualsiasi directory contenente i 2 file (`TOKENIZER_DIR`).

### Opzionali (consigliati per interoperabilità, non richiesti da Perence)

| Percorso | Dimensione | Perché |
|---|---:|---|
| `config.json` | 3.831 B | architettura/geometry per tool HF (non letto dall'engine) |
| `generation_config.json` | 201 B | default sampling per tool HF |
| `tokenizer-compat/` (tokenizer.json 13,3 MB; vocab.json 6,97 MB; merges.txt 3,6 MB; chat_template.jinja 11,9 KB; tokenizer_config.json 8,6 KB) | ~23,9 MB | serving transformers/vLLM nativo senza custom code |
| `preprocessor_config.json` + `processor_config.json` + `video_preprocessor_config.json` | ~1,1 KB | pipeline immagini/video per tool HF |
| `NOTICE.md` | ~1 KB | attribuzione Qwen4-35B-A3B + DFlash2 (Apache-2.0) |

### Da escludere

| Elemento | Dimensione | Motivo |
|---|---:|---|
| `qwen/model-000NN-of-00033.safetensors` (33 shard) + `model.safetensors.index.json` | ~113,67 GB | pesi BF16 originali: il packer li ha già assorbiti in `qwen.h8`; servono solo per *ripacchettare* |
| `dflash/` intera (model.safetensors 790 MB + config + README + LICENSE + .cache) | 790,3 MB | draft già dentro `qwen.h8` (81/81 byte-identici) |
| `qwen/encoding_qwen4.py`, `tokenization_qwen4.py`, `processing_qwen4.py`, `qwen4_detector.py` | ~86 KB | custom code Python per transformers; l'engine è Rust |
| `qwen/.cache/huggingface/` | ~0 | metadati download (commit/sha256/timestamp) — riproducibili, citabili in card |
| `qwen/configuration.json` (`{"task":"image-text-to-text"}`) | 29 B | metadato task HF |
| `qwen/README.md`, `README-tokenizer.md`, `.gitattributes` sorgente | ~24 KB | rielaborati nella model card |
| Cache/compilazione stack: `build/` (target, logs, lock), `events/`, `runs/`, `feed/`, `secrets/`, `nginx.conf`, `auth.py`, `live.py`, zip UI | vari | artefatti runtime/deploy, non checkpoint |
| File temporanei | 0 | il packer scrive `*.partial` e fa rename atomico: nessun residuo |

---

## 11. Attività necessarie prima della pubblicazione

1. **Model card** con: provenienza (repo+revisioni `c93e56b8…` / `162f0a55…`), digest payload
   (`h100-pack --verify`), SHA-256 file `46f17c5a…`, revisione engine `a2c1e65…`, formato
   `PRCH8F01`, istruzioni pack/verify/audit, benchmark (591,4 tok/s single-stream; 5.271,7
   tok/s @64 req — da README upstream), requisiti RAM host per la tabella PLE.
2. **`.gitattributes`** con `qwen.h8 filter=lfs diff=lfs merge=lfs -text` (e `*.safetensors`
   se si inclusiono file HF-compat).
3. **Decisione autorizzazione** (aziendale): pubblicare o meno; distinguere tecnicità/permesso.
4. **NOME repo definitivo** coerente con la famiglia EfestoAI (proposta:
   `EfestoAI/Qwen4-35B-A3B-FP8-H8`).
5. (Opzionale) eseguire `h100-pack --audit qwen dflash qwen.h8` una volta e allegare il report
   RMSE/coseno per layer alla card.
6. (Opzionale) includere `tokenizer-compat/` per chi serve il modello anche con transformers.

---

## 12. Comandi per una futura pubblicazione (non eseguiti)

```bash
# 1) upload (dal workstation con h100-pack già fatto; il file NON viene ricopiato se
#    l'upload può puntare al path remoto — es. mount o rsync locale; in alternativa
#    huggingface-cli usa LFS locale)
hf upload EfestoAI/Qwen4-35B-A3B-FP8-H8 \
  qwen.h8 tokenizer/tiktoken.model tokenizer/tokenizer_config.json \
  LICENSE NOTICE.md README.md .gitattributes --repo-type model

# oppure, se i file restano sulla H100:
scp insiel@h100.insiel.it:/data-raid0/models/perence/qwen4-35b-a3b/qwen.h8 ./   # 73,3 GiB

# 2) download su un'altra H100
hf download EfestoAI/Qwen4-35B-A3B-FP8-H8 --local-dir ./qwen4-fp8

# 3) verifica integrità download
sha256sum ./qwen4-fp8/qwen.h8
# atteso: 46f17c5aeabe6b15f25a3e13b814420a302073cac2a71a68c0d7083ca37951d9
./perence-h100 --verify ./qwen4-fp8/qwen.h8   # digest interno (Merkle payload)

# 4) avvio diretto dai pesi pubblicati (nessuna conversione)
./perence-h100 ./qwen4-fp8/qwen.h8 ./qwen4-fp8/tokenizer \
  --host 0.0.0.0 --port 18000 --slots 4 --capacity 1048576 --kv-dtype fp8 --timings
```

**Versionamento**: una revisione immutabile per ogni repaint — tag/commit HF che fissa
`qwen.h8` +SHA-256 + revisione engine + revisioni sorgente (stesso schema dei `.metadata`
HF già presenti nei `.cache`: commit, sha256, timestamp).

---

## 13. Risposte alle 8 domande

1. **Struttura interna H8** — singolo file: magic `PRCH8F01`(8 B) + len header u64 LE(8 B) +
   SHA-256 header(32 B) + header JSON a offset 48 (mappa `nome→{offset,shape,bytes,kind}` per
   1.720 tensori + digest payload 32 B), zero-padding fino a 2 MiB, payload continuo con
   allineamento 256 B (4096 B per PLE, ultimo tensore). Vedi §3.
2. **Quantizzazione effettiva** — FP8 **E4M3 per-riga** (peak/448, scale F32 per riga di
   output) su sole 331 matrici di proiezione + lm_head; tutto il resto BF16 (embedding, norm,
   router, vision, **drafter**, tabella PLE); MTP escluso; KV cache FP8 E4M3; accumulation F32.
   Vedi §5.
3. **L'artefatto contiene tutti i pesi necessari?** — **Sì**: 1.720 tensori = target
   (E4M3+BF16+scale) + PLE (tabella+metadati) + vision (333) + draft DFlash2 (81,
   byte-identici). Verifica digest OK. Manca solo il tokenizer (2 file, §10).
4. **Dipende ancora dalla directory BF16?** — **Al runtime no, salvo 2 file tokenizer**
   (`tiktoken.model`, `tokenizer_config.json`). I 33 shard, `dflash/` e il codice Python non
   servono più. La directory BF16 serve solo per *ripacchettare* (nuova revisione/requantize).
5. **Portabile tra H100?** — **Sì per i pesi** (dati puri; SXM/NVL/PCIe sm_90; no TP; no
   ricompilazione kernel). **Condizionata per il binario** (x86-64 `target-cpu=native` +
   CUDA 13 driver/runtime: ricompilare se la CPU target cambia baseline). RAM host ≥ ~41 GB
   per la PLE. Verificata solo staticamente (nessun test su seconda macchina).
6. **Pubblicabile su HF nel formato nativo?** — **Sì**: singolo file LFS da 73,32 GiB, senza
   riconversione in Safetensors (il contenitore non è Safetensors; HF non pretende nulla).
   Licenze Apache-2.0 ×2 OK.
7. **File aggiuntivi per il caricamento diretto** — `tiktoken.model` + `tokenizer_config.json`
   (+ il binario engine o sua rebuild; opzionali: config/generation_config, tokenizer-compat,
   LICENSE/NOTICE/card). Vedi §10.
8. **Conversione evitabile del tutto?** — **Sì**: pubblicando `qwen.h8` nativo, una nuova
   installazione = download file+tokenizer (+ build/copia engine) e avvio diretto; `h100-pack`
   serve solo per nuovi repaint (nuove revisioni sorgente o diverso formato).

---

## 14. Fonti ed evidenze tecniche

- **File/sorgenti ispezionati** (tutti su `h100.insiel.it`, percorsi verificati senza
  ricerche indiscriminate): `/data-raid0/models/perence/qwen4-35b-a3b/{qwen.h8,qwen/,dflash/}`;
  `/data-raid0/projects/perence/` (git `a2c1e65…`: `crates/perence-a100/src/weights.rs`,
  `runtime.rs`, `device.rs`, `build.rs`, `build_cuda.rs`, `sm80.rs`, `kernels/`,
  `crates/perence-h100/{Cargo.toml,build.rs,sm90.rs,tests/isa.rs,README.md,src/bin/}`,
  `crates/qwen4-server/src/{qwen4_tokenizer.rs,qwen4_vision.rs,qwen4_chat.rs,live_server.rs}`,
  `crates/qwen4-kernels/src/{ptx_kernels.rs,backend.rs}`, `README.md`,
  `crates/perence-a100/README.md`);
  `/data-raid0/projects/efestoai-h100-qwen4/` (`.env`, `docker-compose.yml`,
  `build-perence-h100.sh`, `build/logs/build-20261231-090130.log`, `build/target/release/`,
  `unified/{compose.yaml,engine.sh,README.md}`).
- **Comandi eseguiti** (read-only): `file`, `xxd`/parse header, `docker inspect/exec/ps/logs`,
  `nvidia-smi`, `lscpu`, `free`, `ldd`, `git log/rev-parse`, `du`, `wc`,
  `h100-pack --verify` (✅ 3,6 s), `sha256sum` (✅ `46f17c5a…`).
- **Verifiche NON effettuate**: esecuzione su seconda H100; `h100-pack --audit`; upload/download
  HF; modalità `--kv-dtype bf16`, `--draft 0`, resume vault; comportamento VRAM a slots
  diversi; ricompilazione su CPU diversa.
- **Digest/revisioni**: payload Merkle OK; SHA-256 file `46f17c5aeabe6b15f25a3e13b814420a302073cac2a71a68c0d7083ca37951d9`;
  sorgente `Qwen/Qwen4-35B-A3B@c93e56b88723044caa5fb44d752795e41f7a0cc8`;
  drafter `RadixArk/Qwen4-35B-A3B-Dflash2@162f0a55c9d0649a91eaf7d4514df15f6c5c95c8`;
  engine `PcificLtd/perence@a2c1e654cbb68da42ed0721670a873b5ea37ed44`;
  image `nvidia/cuda:13.0.2-runtime-ubuntu22.04@sha256:a8e6f18fdf65a26d3815a999a3b7fd0aa14f244db6827af304cf2aa5e9a4817b`.

---

## Verdetto

> **READY** — checkpoint tecnicamente completo, autonomo (pesi+draft+PLE+scale in un solo
> file) e distribuibile come singolo artefatto LFS nativo; condizioni di redistribuzione
> (Apache-2.0 ×2, attribuzione) verificate. Condizioni residue: autorizzazione aziendale alla
> pubblicazione (non verificabile da questa macchina) e — per la portabilità *del binario* —
> rebuild se la CPU della macchina target ha baseline ISA diversa; la portabilità *dei pesi*
> è stata verificata solo staticamente, non mediante esecuzione su una seconda H100.

*Pubblicabilità tecnica ≠ autorizzazione alla pubblicazione: la prima è dimostrata in questo
documento; la seconda spetta al titolare del repository EfestoAI.*
