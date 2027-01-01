# Verifica indipendente PR #6 e PR #7 — candidata 1.1.0-rc.1

Report interno (IT). Verifica tecnica indipendente delle due PR aperte in
vista della release **1.1.0**, con controllo di non-regressione rispetto a
**1.0.1**. Verificatore ≠ implementatore: l'implementatore registrato nei
commenti delle issue è «agente ChatGPT orchestratore unico»; questa
verifica è eseguita da agente distinto (`claude-verificatore-indipendente`).

- **Data**: 2027-01-01 · **Verificatore**: agente OpenCode (sessione isolata)
- **Ambiti**: PR #6 (`issue-5/labels-init`, head `2a96b62`) e PR #7
  (`issue-1/http-https`, head `7ee7c64` = commit `a199e3f` + `a84f568` +
  `7ee7c64` su base `9350ac0`)
- **Riferimenti**: Epic #1, subtask #2/#3/#4, issue #5; PR #6 → issue #5;
  PR #7 → epic #1 (T01 #2, T02 #3, T03 #4)
- **Perimetro**: nessuna implementazione aggiuntiva; nessuna merge; nessuna
  chiusura issue; nessuna pubblicazione Docker Hub; nessun tag/release git.
  Anomalie documentate e segnalate (rework), non auto-fixate.
- **Esito sintetico**: **GO per 1.1.0** (vedi §9), con 1 nota a severità
  bassa e 3 informative (§7) e limiti dichiarati (§8).

## 1. Topologia e baseline (Fase A)

| Referenza | SHA | Stato |
|---|---|---|
| master locale (checkout operativo) | `0ecbfd5` | 1.0.1, pulito, **non toccato** |
| origin/master (base delle PR) | `9350ac0` | «Fix H100 installer execution from curl pipe…» |
| PR #6 head | `2a96b62` | OPEN, MERGEABLE; GitGuardian pass |
| PR #7 head | `7ee7c64` | OPEN, MERGEABLE; CI `integration` success su `a199e3f`, `a84f568`, `7ee7c64` (run 53123982255 / 53124945608 / 53125176849) + GitGuardian pass |

Worktree isolati (checkout operativo intatto):

- `…-verify/pr6` @ `2a96b62` (submodule `upstream/perence` a `a2c1e65`)
- `…-verify/pr7` @ `7ee7c64` (idem)
- `…-verify/report` @ `9350ac0` (ramo `verify-1.1.0-report`, questo report)

Issue #1–#5: tutte OPEN con label `ai:completed`; descrizioni label canoniche
inglesi allineate al `LABEL_DESC` di PR #6.

Comandi: `git worktree add`, `git submodule update --init`, `gh pr view`,
`gh run list/view`, `gh issue view`.

## 2. PR #6 — ghw labels-init (Fase B)

Suite mock (`make test-github-workflow`, worktree pr6): **PASS=102 FAIL=0**
(`logs/ghw-suite-pr6.log`).

Verifiche sul repository reale (`ghw.sh`, log `logs/labels-init-pr6.log`):

| Caso | Esito atteso | Ottenuto |
|---|---|---|
| `labels-init` implicito (repo da git remote) | già-ok=7, rc 0 | `create=0 colore-allineato=0 già-ok=7`, rc 0 |
| `labels-init --repo xcesco/efestoai-h100-qwen4` | già-ok=7, rc 0 | idem |
| idempotenza ×3 | rc 0 | rc 0 ×3 |
| repo inesistente | rc 2 con errore gh visibile | rc 2 |
| repo malformato (`senzaslash`) | rc 2 | rc 2 |
| argomento sconosciuto | rc 2 + usage | rc 2 + `uso: ghw.sh labels-init [--repo owner/name]` |
| `gate 5` con issue in `ai:completed` | NEGATA | `GATE: NEGATA — #5 in ai:completed (non eseguibile; attesa ai:ready)`, rc 2 |

Label delle issue **invariate** da labels-init (#5: `bug`, `ai:completed`);
journal locale `.ghw/journal.log` assente/vuoto (la distinzione
verificatore/implementatore poggia sui commenti GitHub). `bash -n` su ghw.sh
OK (coperto dalla suite mock).

**Esito issue #5: PASS.**

## 3. PR #7 — suite statice e installer (Fase C, laptop)

Tutti i log in `logs/` (worktree pr7, a meno indicazione):

| Suite | Comando | Esito |
|---|---|---|
| Suite installer | `tests/installer/run-tests.sh` | **36 ok / 0 fail** (incl. regressioni `curl \| bash` da stdin) — `installer-run-tests.log` |
| Unit test installer+transport | `python3 -m unittest tests/installer tests/gateway` | 7/7 OK — `installer-transport.log` |
| Gateway (laptop) | `python3 -m unittest discover -s tests/gateway` | 6 OK + 1 skipped (nginx assente sul laptop) — `gateway-laptop.log` |
| Gateway (nginx reale) | suite dentro il container `dev-1` sull'host H100 | **7/7 OK**: nginx 1.18.0 reale + engine mock + auth + reload HTTP→HTTPS→HTTP + SSE/tools + isolamento cookie Secure — `gateway-nginx-h100.log` |
| check-installer | `scripts/check-installer.sh` | **9 ok / 0 fail** — `check-installer.log` |
| verify-pins | `scripts/verify-pins.sh` | **10 ok / 0 fail** — `verify-pins.log` |
| pytest bench | `pytest tests/bench` | 16 passed, 1 skipped — `pytest-bench.log` |
| ci-static | `make test-ci` | **6 ok / 0 fail** (shellcheck `[SKIP]`: binario assente sul laptop) — `test-ci.log` |

README EN/IT: selettore lingua in apertura, sezioni HTTP/HTTPS allineate
(stessa struttura, stessi comandi, stesse limitazioni) verificate su
`git diff 9350ac0..7ee7c64 -- README.md` + confronto manuale.

CI GitHub (workflow «Gateway transport (no GPU)», job `integration`):
success su tutti e 3 i commit della PR (nginx reale su ubuntu-latest +
unittest gateway + suite installer + check-installer). GitGuardian: pass.
Nota: shellcheck non è eseguito nemmeno in CI (coerente con 1.0.1; `bash -n`
copre la sintassi) — limite dichiarato in §8.

## 4. Fixture di migrazione 1.0.1 → 1.1.0-rc.1 (Fase D)

Script `migration-fixture.sh` (laptop, docker/curl/nvidia-smi fake, nessuna
GPU/daemon/rete): install dir rappresentativa 1.0.1 (state senza
`protocol`/`gateway_transport_version`, compose legacy, `.env` con
`PERENCE_*` custom) migrata verso un manifest fixture con
`gateway_transport_version="1"` e `stable=1.1.0-rc.1`.

**71 ok / 0 fail** (`logs/migration-fixture.log`; trace intermedia
`migration-trace.log`). Scenari:

| # | Scenario | Punti chiave verificati |
|---|---|---|
| S1 | `--update` ordinario | release bump; `protocol=https` in state/.env; **HTTPS preservato** da state legacy; certificati SAN persistenti (tls 0700, key 0600, `DNS:localhost`); api-key intatta (0600); pesi riutilizzati via sha-cache (nessun download HF); compose nuovo installato; backup creato; `PERENCE_EXTRA_ARGS`/`PERENCE_DRAFT`/health-interval custom preservati; benchmark intatti; **recreate** (compose up, nessun reload) |
| S2 | `--update --http` esplicito | protocol=http in state/.env/gateway-protocol; warning plaintext; **recreate**; certificato byte-identico preservato; draft preservato |
| S3 | `--reconfigure` HTTP→HTTPS→HTTP | **solo reload nginx** (3 reload, zero compose up); motore intatto; certificato byte-stabile; api-key intatta |
| S4 | rollback su reload fallito | rc≠0; «previous configuration restored»; .env/state/protocol/api-key byte-identici; reload tentato 2× (apply + rollback) |
| S5 | update stessa versione | no-op rc 0, nessun compose |
| S6 | manifest legacy-only | no-op rc 0; `--reconfigure` e `--update --http` rifiutati con istruzione «first migrate»; compose resta legacy; state intatto |
| S7 | import certificato custom | cert installato == custom (fingerprint); originali intatti; key 0600; reload eseguito |
| S8 | coppia custom invalida | rifiuto rc≠0; nessuna dir tls creata; protocol invariato |
| S9 | defaults | fresh install → `protocol: http` (dry-run); state legacy → `protocol: https` preservato (dry-run) |

Worktree pr7 pulito a fine fixture (`git status --porcelain` = 0).

## 5. Verifica in situ sull'host H100 (Fase E)

Host `insielgpu01` (H100 NVL 96 GB, driver 580.178.04). Checkout operativo
`/data-raid0/projects/efestoai-h100-qwen4` (trial install 1.0.1) **migrato
in situ** (scelta utente: la ricreazione del container è il test reale di
migrazione 1.0.1→1.1.0). Stack unificato e altri container host intatti.
Clone sorgente: `…-verify/src` @ `7ee7c64`; `verify-pins` 10/10 anche
sull'host (`verify-pins.log`).

### 5.1 Build immagine candidata

`xcesco/efestoai-h100-qwen4:dev-1` (tag dev per-issue, non pubblicata):
IMAGE ID `sha256:d13fa8896fa2…`, 980 MB, OCI revision `7ee7c64`, contiene
`/usr/local/bin/gateway-transport` e nginx 1.18.0
(`build-dev1.log`). Il tag locale non ha digest repo risolvibile → registry
locale temporaneo `registry:3` su `localhost:5000` per ottenere un digest
manifest (`sha256:3484f374…`) usabile dal manifest fixture. Il digest
Docker Hub definitivo resta un gate di pubblicazione (§8).

### 5.2 Baseline live 1.0.1 (pre-migrazione)

- `/health` 200 in 0.0116 s; streaming SSE con reasoning delta OK.
- C1 ×3 (`measure.py`, mediana): first byte **12,3 ms**, TTFT content
  **39,8 ms**, totale 133 ms, ~**1274 tok/s** content
  (`baseline-101-measure.json`).
- Snapshot: container StartedAt `09:46:32Z`, engine PID **745782**, VRAM
  motore **37 778 MiB**.

### 5.3 Migrazione in situ 1.0.1 → 1.1.0-rc.1

`install.sh --update --dir …/efestoai-h100-qwen4 -y --source-dir …/fix`
(manifest fixture: entry `1.1.0-rc.1` con digest `3484f374…`,
`gateway_transport_version="1"`, `stable=1.1.0-rc.1`; `migration-insitu.log`):

- preflight: GPU H100 NVL 95830 MiB, driver 580.178.04, RAM 503 GiB, disk
  13110 GiB (need ~83); pesi **riutilizzati** (sha-cache ×3, nessun
  download); magic H8 `PRCH8F01` ok; image «present locally».
- **Container Recreated** (unica ricreazione della finestra); health
  `healthy`; smoke 4/4: `/health`, `/v1/models` serve `qwen4`, chat OpenAI,
  streaming.
- State post-migrazione: `release=1.1.0-rc.1`, `protocol=https`
  (**preservato**), `gateway_transport_version=1`, `token_source=preserved`,
  `slots=4`, `capacity=1048576`, `kv_dtype=fp8`, `draft=` (auto DFlash2),
  `alias=qwen4`, `port=8000`, `bind=0.0.0.0`.
- `.env`: `EFESTOAI_PROTOCOL="https"`, immagine al digest fixture,
  `PERENCE_*` invariati.
- TLS: certificati SAN persistenti in `secrets/tls/` (dir 0700, key 0600),
  SAN `DNS:localhost, IP:127.0.0.1, IP:::1, DNS:insielgpu01`;
  `secrets/gateway-protocol` = `https`; backup
  `.installer-backup.*` creato con api-key precedente.
- Compose installato = compose transport nuovo (sha `de349361…`);
  healthcheck `gateway-transport health`.
- Motore: `/opt/perence-h100 … --slots 4 --capacity 1048576 --kv-dtype fp8
  --served-name qwen4 --timings`; **4 slot × 262144 fair-share**; VRAM idle
  **37 708 MiB** (≡ baseline 1.0.1).

### 5.4 Controlli post-migrazione

| Controllo | Risultato |
|---|---|
| C1 ×3 (`post-migration-measure.json`) | mediana first byte 14,6 ms, TTFT content **51 ms** (range 38,3–55,7 — sovrapposto al range 1.0.1 di 35,3–53,2 ms), ~1143 tok/s content |
| Matrice auth | no-auth 401, wrong 401, good 200, `/health` 200 senza auth, `/ui/` 302→login 200 |
| Tool calling (SSE) | `tool_calls` + `get_weather` + `Rome` + `[DONE]` |
| Login UI | 303 → `/ui/`, `Set-Cookie: __Secure-perence=…; HttpOnly; SameSite=Strict; Secure; Max-Age=28800` |
| Contesto lungo ~171k char | TTFT **1,345 s**, needle «42719» trovato, risposta corretta (`longctx-result.json`) |
| VRAM sotto carico | motore 40 562 MiB; GPU 57 259 MiB used / 38 062 free (gli altri 2 container vllm ~16,7 GiB intatti) |
| `make test-api` | **18 ok / 0 fail** (auth matrix, streaming, usage, gap documentati 404) |
| `make test-security` | **12 ok / 2 fail** — chiave API legacy preservata (vedi anomalia A1) |
| `make test-multimodal` | **6 ok / 0 fail** (vision + reasoning_content) |
| `make test-agentic` | **10 ok / 0 fail** (multi-turn tool calling) |

### 5.5 Ricreazione vs reload (evidenza differenziale)

| Operazione | StartedAt container | PID engine | Effetto |
|---|---|---|---|
| `--update` (migrazione) | `09:46:32Z` → `11:16:03Z` | 745782 → **761667** | **recreate** (atteso) |
| `--reconfigure --http` | `11:16:03Z` invariato | 761667 invariato | **solo reload** nginx; `protocol=http`; warning plaintext |
| `--reconfigure --https` | `11:16:03Z` invariato | 761667 invariato | **solo reload**; certificato fingerprint `B9:D9:34:63…` **riutilizzato byte-identico**; `/health` https 200; plaintext su porta SSL → 400 (atteso) |

Log: `reconfig-http.log`, `reconfig-https.log`. Durante il cambio scheme il
primo probe del loop di retry fallisce transitoriamente (400 su porta SSL /
«wrong version number» su porta plaintext) ed è assorbito dal loop 20×1 s di
`transport.sh` — comportamento documentato, non anomalia.

### 5.6 Campagna benchmark `verify-1.1.0-rc.1`

Runner ufficiale (`scripts/run-benchmark.sh`, protocollo congelato):
suite `throughput`, concurrency 1/2/4/8, 3 repliche, 50 richieste,
in/out 2048/128, warmup 10, temperature 0, seed 42 — parametri per unità
identici al run `release-1.0.0` (manifest.json). Il protocol hash cambia
(`7240e4b4d466b203` vs `af23eaeb8fb28f11`) perché la campagna ha eseguito
la sola suite `throughput` (subset del protocollo 1.0.0 che includeva
anche speedbench+longctx); il confronto per unità è apples-to-apples.
Output `benchmarks/results/verify-1.1.0-rc.1/` (12/12 unità, 0 errori,
`checkpoints.json` + `raw-results.jsonl` completi).

| Token/s in output (mediana di 3 repliche) | C1 | C2 | C4 | C8 |
|---|---:|---:|---:|---:|
| Throughput · baseline `release-1.0.0` | 406,6 | 405,6 | 567,8 | 521,4 |
| Throughput · candidata `verify-1.1.0-rc.1` | **445,1** | **466,5** | **574,7** | **583,4** |
| Δ mediana | +9,5% | +15,0% | +1,2% | +11,9% |
| Errori | 0 | 0 | 0 | 0 |

TTFT p50 (mediana repliche, ms): C1 98,4 → **88,3–90,3**; C2 252–254 →
**239–243**; C4 352–432 → **302–328**; C8 1214–1392 → **1261–1272**
(nel range baseline). Variabilità intra-run candidata ±0,8% (C1 441,8–445,3).

### 5.7 Confronto vs baseline

Nessuna regressione a nessun carico: mediana ≥ baseline a C1/C2/C4/C8 e
TTFT p50 migliorata o nel range baseline. Il guadagno a C1/C2 (+9,5/+15,0%)
supera la variazione intra-run (±0,8%) ed è plausibilmente riconducibile
allo stato host/motore della finestra (draft DFlash2 in auto, orologio
GPU, stato del KV cache) più che a mutazioni del motore — il binario
engine è identico (stesso submodule `a2c1e65` + stesse patch). Il criterio
della verifica è comunque **non-regressione**, soddisfatto in tutti e 8 i
punti (4 concurrency × 2 metriche). Confronto aggiuntivo single-stream C1
(misura `measure.py`, prompt corto, nessuna prefill): TTFT content mediano
39,8 ms (1.0.1 live pre-migrazione) → 51,0 ms (candidata post-migrazione),
range 1.0.1 35,3–53,2 ms sovrapposto al range candidata 38,3–55,7 ms —
rumore da esecuzione, nessuna regressione.

## 6. Esito per issue

| Issue | PR | Esito | Evidenze |
|---|---|---|---|
| #2 (T01 gateway transport HTTP/TLS + compose) | #7 | **PASS** | §3 (gateway nginx 7/7, CI integration), §4 (S1–S4, S7–S9), §5.5 (reload-only) |
| #3 (T02 installer HTTP default + migrazione transazionale) | #7 | **PASS** | §3 (installer 36/0, unit 7/7), §4 (S1/S2/S5/S6), §5.3 (migrazione in situ), §5.4 |
| #4 (T03 test integrazione + pin release + docs bilingual) | #7 | **PASS** | §3 (check-installer 9/9, verify-pins 10/10, README EN/IT, CI), §5.1 (pin+digest) |
| #1 (Epic HTTP default / HTTPS opzionale / reconfigure) | #7 | **PASS** (epic-check dopo #2/#3/#4) | aggregato delle righe sopra + §5.6–5.7 |
| #5 (labels-init esplicito + fail-closed) | #6 | **PASS** | §2 (102/0, rc 2 fail-closed, idempotenza, gate NEGATA) |

## 7. Anomalie e severità

| ID | Severità | Descrizione |
|---|---|---|
| A1 | **Bassa** (non regressione) | `test-security`: 2 check sulla chiave API falliti (attesa 64 hex minuscoli, trovata 37 char mixed-case) — la trial install conserva la **chiave legacy 1.0.1** (`vllm_…`, 36 char, `token_source=preserved`). Il check identico esiste in 1.0.1 (`master`): stesso esito atteso su 1.0.1 → non regressione. Il path di generazione nuovo (`openssl rand -hex 32`) è verificato dalla suite installer. Opzione utente: `--rotate-token` per allineare la chiave (decisione fuori perimetro). |
| A2 | Informativa | `nginx -t` del path `gateway-transport reload` emette `[alert] could not open error log file: /var/log/nginx/error.log (Permission denied)`: il processo ausiliario gira come uid 1000 e `/var/log/nginx` è root-owned; nginx apre il path default compilato prima di leggere `error_log /dev/stderr` dal config. Il test passa comunque («syntax is ok / test is successful») e il demone nginx è invariato. Cosmetico. |
| A3 | Informativa | Al cambio di scheme il primo probe di `transport.sh` fallisce transitoriamente (400 / SSL wrong version) finché il reload non è effettivo; il loop di retry (20×1 s) lo absorbe — esito finale sempre «nginx reloaded». Comportamento atteso. |
| A4 | Informativa | L'immagine dev locale `dev-1` non ha digest repo risolvibile (`<none>`): la verifica ha usato un registry locale temporaneo (`registry:3`, digest `3484f374…`). Il pin del digest Docker Hub resterà alla pubblicazione (§8). |

Nessuna anomalia con severità alta/media; nessun rework richiesto.

## 8. Limiti della verifica

1. **Campagna benchmark ridotta**: suite `throughput` (12 unità) contro la
   baseline completa `release-1.0.0` (46 unità: throughput+speedbench+longctx).
   Speedbench e longctx non rieseguiti sulla candidata; spot-check long
   context C1 fatto (§5.4, 171k char). I workloads sono congelati (checksum
   invariati dal protocollo), quindi il confronto per unità è
   apples-to-apples (vedi §5.6 per l'hash del protocollo).
2. **shellcheck** assente sul laptop (`[SKIP]` in ci-static) e non eseguito
   in CI (coerente con 1.0.1): `bash -n` copre la sintassi di tutti gli
   script (20 file).
3. **Immagine non pubblicata**: digest Docker Hub, tag git `1.1.0`,
   aggiornamento `stable`+`MANIFEST_SHA256` nello stesso commit e
   pubblicazione release restano gate separati (release-notes-Unreleased).
4. **H100-only** per design: nessun test aarch64/altra GPU (fuori
   distribuzione).
5. **Finestra di test**: la trial install è rimasta sulla candidata al
   termine della finestra (decisione utente registrata in §9); il registry
   locale temporaneo è stato rimosso.
6. Un solo host H100 NVL; lo stack unificato (~54 GiB GPU) e gli altri
   container host non sono stati toccati; l'engine della trial install è
   l'unico motore del perimetro.

## 9. GO/NO-GO per 1.1.0

**GO.** PR #6 e PR #7 verificate indipendentemente: tutte le suite
locali e in situ passano (eccezione nota A1, chiave legacy, non
regressione); la migrazione in situ 1.0.1→1.1.0-rc.1 preserva protocollo
HTTPS, chiave, pesi e geometria 4×256K; il reconfigure è reload-only con
certificato persistente; nessuna regressione misurabile vs 1.0.1/1.0.0
(§5.6–5.7). I gate di release ordinari (pubblicazione, pin digest,
stable, note) sono stati completati il 2027-01-01 — §11.

Decisione finestra (utente, 2027-01-01): **trial install mantenuta sulla
candidata 1.1.0-rc.1**; registry locale `localhost:5000` rimosso (immagine
`d13fa8896fa2` conservata nello store locale). Sanity post-chiusura:
container `healthy`, engine PID 761667 invariato, `/health` 200,
`/v1/models` auth 200, VRAM motore 40 960 MiB. Rollback a 1.0.1 ancora
possibile dalla directory `.installer-backup.*` finché non sovrascritta.

## 10. Riferimenti GitHub

- Issue: #1, #2, #3, #4, #5 (tutte `ai:verified`) · PR: #6 (`2a96b62`),
  #7 (`7ee7c64`) — entrambe OPEN/MERGEABLE, nessuna merge/chiusura.
- Questo report: ramo `verify-1.1.0-report` (base `9350ac0`), commit
  `030d7e6` (report + evidenze), `d974860` (risultati benchmark) e
  aggiornamenti successivi dello stesso ramo.
- Commenti di verifica: `ghw verify` su #1–#5 (verificatore
  `claude-verificatore-indipendente` ≠ implementatore «agente ChatGPT
  orchestratore unico») + commenti su PR #6
  (issuecomment-8279778198) e PR #7 (issuecomment-8279778589).
- Log completi: repo `reports/evidence/verify-1.1.0-rc1/` (copie dei log
  laptop + output host H100) e `benchmarks/results/verify-1.1.0-rc.1/`.

## 11. Aggiornamento — pubblicazione 1.1.0 (2027-01-01, post-verifica)

Autorizzazione esplicita utente («procedi a publish»). Sequenza eseguita:

1. **Merge PR** (merge commit, SHA verificati preservati in storia):
   PR #6 → `849e8ad`, PR #7 → `90ddd1e` (PR #7 era draft → portata ready).
2. **Immagine release**: build su H100 dal clone aggiornato a `90ddd1e`
   (`make build IMAGE_VERSION=1.1.0`, BUILD_SHA `90ddd1e…`,
   TARGET_CPU `x86-64-v3`) → IMAGE ID `860cfb0706d9`, 979.784.235 byte
   estratti (0,91 GiB); binario engine **identico byte-identico** alla
   build dev-1 di verifica; vs build immagine 1.0.1: 66 byte differiti
   (`.note.gnu.build-id` + mtime tabella cubin; stessi sorgenti,
   toolchain, flag — 14.001.920 byte).
3. **Push Docker Hub**: `1.1.0` + `latest` (precedente 1.0.1) → digest
   remoto **`sha256:fc94e9e81c81a6a3906c1bd63256b12dd21cff2fdca16af78e6788c4cbd3e777`**
   (manifesto v2 single-arch, 1 layer; 687.061.816 byte compressi =
   0,64 GiB). Tag Hub finali: `1.0.0`, `1.0.1`, `1.1.0`, `latest`.
4. **Re-pin (stesso commit `1ec2107`)**: voce manifest `1.1.0`
   (digest remoto, `gateway_transport_version: 1`, engine/cuda/models
   copiati, disk 0,64/0,91 GiB, `min_free` 85) + `stable: 1.1.0` +
   `MANIFEST_SHA256=0953399e…` e `SCRIPT_VERSION=1.1.0` in `install.sh`
   + default `IMAGE_VERSION=1.1.0` nel Makefile; `verify-pins` 10/10;
   gate `make test-installer` 36/0 e `make test-ci` 6/0. Release
   precedenti non marcate transport-capable.
5. **Refs + docs (`eeb2900`)**: README EN/IT (HTTP default ora stabile,
   sezione transport rilasciata, link release, dimensioni immagine),
   `.env.example`/`engine-defaults`/fixture check-installer → 1.1.0,
   conteggio check in `docs/release.md` (31→36), benchmark-history
   IT+EN (campagna `verify-1.1.0-rc.1`).
6. **Note di release (`c6de051`)**: `release-notes-1.1.0.md` (IT, esito
   verificato per issue #1–#5), `github-release-body-1.1.0.md` (EN/IT),
   `dockerhub-description-1.1.0.md` (EN); note Unreleased consumate.
7. **Tag + release**: tag annotato `1.1.0` su `c6de051`, push
   `origin master 1.1.0`; GitHub release
   <https://github.com/xcesco/efestoai-h100-qwen4/releases/tag/1.1.0>
   (body EN/IT); descrizione Hub aggiornata via API (JWT): short
   97 byte + full_description 10.861 byte, verificata in rilettura.
8. **Install refresh (trial install H100)**: `curl … master/install.sh |
   bash -s -- --update --dir …` → stato `release=1.1.0`, immagine
   `xcesco/efestoai-h100-qwen4@sha256:fc94e9e8…` («present locally»),
   pesi riutilizzati (sha-cache ×3, nessun download), chiave preservata,
   **protocol=https preservato**, container **Recreated** (seconda
   ricreazione della finestra: PID engine 761667→782726, StartedAt
   12:32:32Z), health `healthy`, smoke ok, chat «REFRESH OK». Tag
   `localhost:5000/…:dev-1` rimosso (immagine `d13fa889` resta nello
   store come tag dev-1). Log: `refresh-110.log` (evidenze H100).

La verifica indipendente (§1–§10) resta invariata: **GO**; i gate di
release sono completati. La candidata verificata (`dev-1`, digest locale
`3484f374…`) e l'immagine pubblicata (`1.1.0`, digest `fc94e9e8…`)
condividono gli stessi layer; differiscono solo i label OCI
(versione/revisione/data).

**Decisione operativa post-pubblicazione (utente, 12:42):** la trial
install passa a **HTTP** con `--reconfigure --http` — reload nginx
soltanto (PID engine 782726 e StartedAt 12:32:32 invariati); certificati
inattivi su disco in `secrets/tls/`; riattivazione con
`--reconfigure --https`. Log: `reconfig-http-post-release` (stesso
comportamento di §5.5).

## Appendice — comandi principali riproducibili

```bash
# Fase B (worktree pr6)
make test-github-workflow
bash scripts/github-workflow/ghw.sh labels-init --repo xcesco/efestoai-h100-qwen4
bash scripts/github-workflow/ghw.sh gate 5

# Fase C (worktree pr7)
tests/installer/run-tests.sh
python3 -m unittest discover -s tests/installer -v
python3 -m unittest discover -s tests/gateway -v
scripts/check-installer.sh && scripts/verify-pins.sh && make test-ci

# Fase D
bash /tmp/opencode/verify-1.1.0/migration-fixture.sh   # 71 ok / 0 fail

# Fase E (host H100, clone …-verify/src @ 7ee7c64)
bash install.sh --update --dir /data-raid0/projects/efestoai-h100-qwen4 -y \
  --source-dir /data-raid0/projects/efestoai-h100-qwen4-verify/fix
bash install.sh --dir …/efestoai-h100-qwen4 --reconfigure --http -y
bash install.sh --dir …/efestoai-h100-qwen4 --reconfigure --https -y
for t in test-api test-security test-multimodal test-agentic; do
  bash scripts/$t.sh --key-file …/secrets/api-key; done
EFESTOAI_RUN_ID=verify-1.1.0-rc.1 SUITES=throughput CONCURRENCY=1,2,4,8 \
  REPLICATES=3 NUM_REQUESTS=50 bash scripts/run-benchmark.sh --key-file …
```