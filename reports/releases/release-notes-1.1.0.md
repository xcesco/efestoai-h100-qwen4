# Release notes — 1.1.0

**EfestoAI H100 Qwen4 1.1.0** — release di gateway transport: HTTP di
default per le nuove installazioni, TLS persistente opzionale, migrazione
transazionale dalla 1.0.1, riconfigurazione del protocollo con solo
reload; fix `labels-init`.

Data: 2027-01-01 · Stato: pubblicata (immagine `1.1.0` + `latest` su
Docker Hub; release GitHub `1.1.0`; checklist
[docs/release.md](../../docs/release.md) completata). Verifica
indipendente PR #6/#7 (verificatore `claude-verificatore-indipendente`
≠ implementatore «agente ChatGPT orchestratore unico»): report
[`verification-report-1.1.0-rc1.md`](verification-report-1.1.0-rc1.md),
ramo `verify-1.1.0-report`.

## Contenuto

| Campo | Valore |
|---|---|
| Modello | Qwen4-35B-A3B **H8 FP8** + DFlash2 integrato (alias servito `qwen4`) — invariato |
| Motore | Perence `a2c1e654cbb6` + `patches/h100-nvl` 0001/0002 — binario engine **identico alla build dev-1 di verifica** (14.001.920 byte); 66 byte differiti dal build immagine 1.0.1 (`.note.gnu.build-id` + mtime nella tabella sorgenti del cubin; stessi sorgenti, toolchain e flag — stesso pattern 1.0.0→1.0.1) |
| Checkpoint | [EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2](https://huggingface.co/EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2) @ `7cd460fbdcea` — invariato (montato `:ro`, fuori dall'immagine) |
| Immagine | `xcesco/efestoai-h100-qwen4:1.1.0` @ `sha256:fc94e9e81c81a6a3906c1bd63256b12dd21cff2fdca16af78e6788c4cbd3e777` (linux/amd64; **layer singolo**; 0,64 GiB compressa / 0,91 GiB estratta — 687.061.816 / 979.784.235 byte) |
| Transport | `gateway_transport_version: 1` — gateway nginx HTTP/TLS, helper `gateway-transport` (prepare/reload/health), certificato SAN persistente |
| Piattaforma | NVIDIA H100 NVL/SXM/PCIe (Hopper sm_90a), x86_64, driver R580+ (CUDA 13) — invariata |
| Preset validato | 4 slot · capacità KV condivisa 1.048.576 token · KV FP8 · DFlash2 auto · vision on — invariato |
| Disco minimo | 85 GiB totali (pesi 73,32 + immagine 0,64+0,91 + headroom 10; check installer pesi+margine=83 invariato) |

## Issue risolte (verificate)

| Issue | Titolo | Esito verificato |
|---|---|---|
| [#1](https://github.com/xcesco/efestoai-h100-qwen4/issues/1) | [EPIC] HTTP by default, optional HTTPS and in-place transport reconfiguration | **GO**: migrazione in situ 1.0.1→1.1.0 con recreate unico (HTTPS/api-key/pesi/4×256K preservati); reconfigure HTTP↔HTTPS reload-only (PID engine e StartedAt invariati, certificato byte-identico) |
| [#2](https://github.com/xcesco/efestoai-h100-qwen4/issues/2) | [T01] Gateway transport HTTP/TLS and compose contract | Suite nginx reale **7/7** (container, nginx 1.18.0): auth, SSE/tools, isolamento cookie Secure, reload con rollback; CI `integration` success su `a199e3f`/`a84f568`/`7ee7c64` |
| [#3](https://github.com/xcesco/efestoai-h100-qwen4/issues/3) | [T02] Installer HTTP default and transactional transport migration | Suite installer **36/0** + unit **7/7**; fixture migrazione **71/0** (S1–S9: HTTPS preservato, cert SAN persistente, backup, rollback su reload fallito, no-op, manifest legacy rifiutato, cert custom, defaults); migrazione in situ con backup |
| [#4](https://github.com/xcesco/efestoai-h100-qwen4/issues/4) | [T03] Transport integration tests, release pins and bilingual setup docs | check-installer **9/9**, verify-pins **10/10** (laptop + H100), README EN/IT allineati (stessi dati/comandi/limitazioni), CI + GitGuardian verdi |
| [#5](https://github.com/xcesco/efestoai-h100-qwen4/issues/5) | Fix labels-init: explicit repository and fail-closed error reporting | Suite mock **102/0**; repo reale `già-ok=7` idempotente ×3; fail-closed rc 2 (repo inesistente/malformato, arg invalidi); `gate 5` NEGATA; label issue invariate |

Transizioni `ai:completed → ai:verified` via `ghw verify` (ordine
#2/#3/#4 → epic-check → #1 → #5); commenti di verifica su #1–#5 e PR
#6/#7. PR unite come merge commit (`849e8ad` PR #6, `90ddd1e` PR #7):
gli SHA verificati restano in storia.

## Cosa cambia

1. **HTTP di default per le nuove installazioni** (`EFESTOAI_PROTOCOL=http`);
   HTTPS opzionale (`--https`) con certificato SAN **persistente**
   (`secrets/tls/server.crt`/`server.key`, dir 0700 / key 0600) oppure
   certificato/key PEM propri (`--tls-cert`/`--tls-key`, `--tls-hostname`).
   Le installazioni migrate dalla 1.0.1 **tengono HTTPS**. HTTP è
   plaintext: rete fidata e isolata, oppure TLS.
2. **Migrazione transazionale** (`install.sh --update`): 1.0.1 → 1.1.0
   ricrea il container una volta (compose transport + gateway), con
   api-key, pesi (sha-cache riutilizzata, nessun download), impostazioni
   custom `.env` e protocollo preservati; backup `.installer-backup.*`;
   rollback su verifica fallita.
3. **Riconfigurazione reload-only** (`install.sh --reconfigure
   --http|--https`): solo reload nginx, motore intatto — verificato su
   H100 (PID engine e StartedAt del container invariati, certificato
   riutilizzato byte-identico).
4. **`labels-init`** (`ghw.sh labels-init [--repo owner/name]`): target
   esplicito, fail-closed rc 2 con errori gh visibili, idempotente,
   label issue non toccate.
5. **Re-pin**: voce manifest `1.1.0` (`stable: 1.1.0`, digest remoto,
   `gateway_transport_version: 1`) + `MANIFEST_SHA256`/`SCRIPT_VERSION`
   in `install.sh` + default Makefile — stesso commit; `verify-pins.sh`
   10/10. Le release precedenti non sono marcate transport-capable.

## Verifiche

- Suite (laptop): installer 36/0, unit installer+gateway 7/7, gateway
  nginx reale 7/7 (container H100), check-installer 9/9, verify-pins
  10/10, ci-static 6/0 (shellcheck `[SKIP]`: assente, anche in CI),
  pytest bench 16+1 skip.
- Fixture migrazione (docker/curl/nvidia-smi fake): **71/0** su S1–S9.
- In situ H100 (trial install migrata): smoke 4/4; test-api 18/18;
  test-security 12+2 (api-key legacy 36 char preservata — check identico
  presente in 1.0.1, non regressione); test-multimodal 6/6; test-agentic
  10/10; contesto lungo ~171k char (needle trovato); VRAM motore 37,7 GiB
  idle ≡ 1.0.1.
- Ricreazione vs reload: `--update` → recreate (PID engine 745782→761667,
  StartedAt mutato); `--reconfigure` ×2 → reload-only (PID/StartedAt
  invariati, fingerprint certificato identico).
- Campagna benchmark `verify-1.1.0-rc.1` (suite `throughput`, protocollo
  congelato, 12 unità, 0 errori): mediani C1 445,1 / C2 466,5 / C4 574,7
  / C8 583,4 tok/s vs `release-1.0.0` 406,6/405,6/567,8/521,4 —
  **nessuna regressione**; TTFT p50 candidata migliorata o nel range
  baseline. Grezzi:
  [`benchmarks/results/verify-1.1.0-rc.1/`](../../benchmarks/results/verify-1.1.0-rc.1/).
- Anomalie: A1 bassa (chiave legacy preservata, non regressione); A2–A4
  informative (alert cosmetico `nginx -t` sul path reload; probe
  transitorio al cambio scheme assorbito dal retry; digest locale via
  registry temporaneo — il digest Hub è fissato in questo commit).

## Installazione

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
```

Aggiornamento dalla 1.0.1: `install.sh --update` (idempotente; chiave,
pesi e protocollo preservati; container ricreato una volta). Cambio
protocollo: `install.sh --reconfigure --http|--https`. Comandi completi
in README EN/IT e [docs/config.md](../../docs/config.md).

## Limitazioni note

Comunque la 1.0.0 (H100-only; `/v1/messages` assente; `EFESTOAI_NODE_ID`
letterale) — il TLS self-signed rigenerato a ogni avvio è **corretto**
(certificato SAN persistente dalla 1.1.0) — più:

- shellcheck assente su laptop e CI (`bash -n` copre la sintassi).
- Campagna di verifica limitata alla suite `throughput` (12 unità);
  speedbench/longctx non rieseguiti sulla candidata (spot-check long
  context C1 eseguito).
- HTTP è plaintext: chiave API e prompt in chiaro (rete isolata o HTTPS).