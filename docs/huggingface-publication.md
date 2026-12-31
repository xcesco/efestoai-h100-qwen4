# Pubblicazione Hugging Face — Qwen4-35B-A3B-H8-FP8-DFlash2

Data: 2026-12-31 · Sorgente: `insiel@h100.insiel.it:/data-raid0/models/perence/qwen4-35b-a3b`
· Modo: upload diretto dalla H100 via SSH (tool `hf` / `huggingface_hub` + Xet), nessun
transfer del checkpoint sulla workstation, nessuna ricopia dei 79 GB.

---

## 1. Esito

| Campo | Valore |
|---|---|
| Repo | <https://huggingface.co/EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2> |
| Tipo | `model` (creato da `hf repos create --type model --private --exist-ok`) |
| Visibilità | **public** (creato private; reso pubblico su approvazione EfestoAI, 2026-12-31) |
| Revisione pubblicata | `main` @ `7cd460fbdcea06aad6ab7e54583e5f2d721c9a97` |
| Commit 1 | `2bd16152ac3606910ca14b9a4d877db2f269a4ff` — `qwen.h8` |
| Commit 2 | `6fc357198d8f0d33644b820f17f7903885b1aa2a` — documentation + tokenizer |
| Commit 3 | `7cd460fbdcea06aad6ab7e54583e5f2d721c9a97` — sync manifest.json + SHA256SUMS (visibilità public) |
| Durata totale upload | **607 s ≈ 10 min 7 s** (staging + 2 commit + verification inclusa nella finestra misurata) |
| Token | `efestoai-model-publisher` (fine-grained, scope org `EfestoAI` esteso dall'utente); **non revocato** |

## 2. File pubblicati (tree `main`, recursive)

| Path | Size (B) | Storage | Verifica |
|---|---:|---|---|
| `qwen.h8` | 78,725,283,840 | LFS/Xet | oid `46f17c5a…37951d9` = SHA-256 locale ✓ |
| `tokenizer/tiktoken.model` | 4,827,458 | LFS | oid `0962a705…dda7315` ✓ |
| `tokenizer/tokenizer_config.json` | 7,334 | git | size ✓ |
| `README.md` | 11,786 | git | sha256 raw = locale (`22561d14…`) ✓ |
| `LICENSE` | 11,544 | git | size ✓ (Apache-2.0, copia dal source) |
| `NOTICE.md` | 2,158 | git | size ✓ |
| `manifest.json` | 5,393 | git | JSON valido, size ✓ |
| `SHA256SUMS` | 569 | git | sha256 raw = locale (`869df7d6…`) ✓ |
| `.gitattributes` | 1,563 | git | **auto-generato dal CLI `hf`** (pattern LFS standard + `qwen.h8 filter=lfs`) |

LFS oid è lo SHA-256 del blob calcolato dallo storage Hub: verifica di integrità **remota**
senza ri-scaricare i 78 GB. Livello dichiarato: (a) pre-upload locale — `h100-pack --verify`
(digest Merkle payload) + `sha256sum` sull'intero file; (b) post-upload — oid LFS Hub uguali
ai digest locali + confronto byte-per-byte dei file piccoli (README, SHA256SUMS) + metadati
della card (front matter, tag, `private`, `sha`).

## 3. Card e metadati

Front matter valido sulla Hub: `license: apache-2.0`, `base_model: Qwen/Qwen4-35B-A3B`,
`base_model_relation: quantized`, `pipeline_tag: image-text-to-text`, 14 tag richiesti
(qwen4, moe, fp8, h8, perence, nvidia, h100, hopper, dflash2, speculative-decoding,
multimodal, quantized, local-inference, efestoai) + tag derivati automaticamente dalla Hub.
Nessun `library_name` non riconosciuto, nessun widget. Card interamente in inglese.

## 4. Riproducibilità (script senza credenziali)

`scripts/publish-hf.sh` — ri-eseguibile e riprendibile (Xet dedup + retry):

1. staging dei soli file piccoli (`huggingface/` + tokenizer) via tar su SSH in
   `/tmp/efestoai-hf-stage` sulla H100;
2. token via **stdin** (mai in argv, mai su disco persistente: `umask 077`, rimosso a fine);
3. `hf auth whoami` → `hf repos create --exist-ok` → `hf upload` (riprova fino a 3×);
4. cleanup stage + token remoto.

Credenziali: `$HF_TOKEN` o `$HF_TOKEN_FILE` (default `~/.config/efestoai/hf-token`);
nessun token nel repo, negli history git, negli script o nei log.

## 5. Impatto sulla H100 (non distruttivo)

- Container `efestoai-h100-unified-{engine,gateway,auth,dashboard,telemetry}`: **Up 2 h**
  (stesso uptime, nessun restart); motore `perence-h100` stesso PID, mai riavviato.
- GPU: 54,195 / 95,830 MiB invariati; upload su CPU/rete (nessun context GPU aggiuntivo).
- Rete: Xet ha inviato solo **32,4 GB di dati nuovi** (il resto deduplicato rispetto alla
  cache locale): 78,7 GB logici in ~8 minuti di upload effettivo.
- Disk H100: stage tmp rimosso; cache `~/.cache/huggingface` ~32 GB (esistente).

## 6. Problemi incontrati

1. **403 su `repos create`**: il token era scope-only-utente (`xcesco`); l'org `EfestoAI`
   esisteva ma senza `repo.write`. Risolto estendendo lo scope dalla UI Hub (riprova.ok).
2. **`hf: command not found`** via SSH non-login: fix `export PATH="$HOME/.local/bin:$PATH"`
   nello script (comportamento atteso di `ssh host cmd`).
3. **`.gitattributes` inatteso**: aggiunto automaticamente dal CLI `hf` al primo upload
   (pattern LFS standard + riga `qwen.h8`); innocuo e coerente, tenuto.
4. Portabilità SXM/PCIe e ISA della CPU: verificate **staticamente** (vedi audit §8), non
   eseguite su seconda macchina.

## 7. Operazioni rimanenti

- [x] **Approvazione utente** → resa pubblica il 2026-12-31 (`hf repos settings … --public`;
      manifest.json + SHA256SUMS sincronizzati con il nuovo stato, commit `7cd460f`).
- [ ] (Opzionale) test eseguito su H100 SXM/PCIe per chiudere la portabilità dinamica.
- [ ] Push del repository GitHub (`git push -u origin main`) — remote vuoto, in attesa.
