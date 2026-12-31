# AGENTS.md — Operating rules for efestoai-h100-qwen4

Progetto: distribuzione containerizzata **H100-only** di Perence Qwen4
(`xcesco/efestoai-h100-qwen4`): immagine `xcesco/efestoai-h100-qwen4`
(linux/amd64, Hopper sm_90a) + checkpoint H8 FP8 su Hugging Face +
installer one-command. Per la stabile consulta la release pubblicata su
GitHub; la versione upstream del motore è distinta dalla versione di
EfestoAI.

## Build e versioni

- Sviluppo per issue: tag Docker `dev-<numero issue>` locale per default.
  Mantieni la versione ufficiale (`1.0.0`) e registra le modifiche in
  `Unreleased` (release notes in `reports/releases/`).
- Nessun push automatico delle immagini dev né dei tag Git. Solo su
  richiesta esplicita dell'utente si pubblica il tag indicato, con test e
  verifica pin. Questo permesso non si estende alle build successive, a
  `latest` o alle release.
- Build cumulativa: perimetro e versione derivano dalla milestone GitHub.
  Verifica i commit inclusi e lo stato `ai:verified` di tutte le issue
  prima della RC locale `X.Y.Z-rc.N`.
- Pin obbligatori e coesi (li controlla `scripts/verify-pins.sh`):
  gitlink del submodule `upstream/perence` == `ARG PERENCE_REF` del
  Dockerfile == revisione nel manifest; checksum di `install-manifest.json`
  (rinforzato da `MANIFEST_SHA256` in `install.sh`, stesso commit) e di
  `deploy/docker-compose.yml`; digest delle base image nel Dockerfile.
  Il digest dell'immagine publishata si inserisce SOLO dopo il push su Docker
  Hub (`docker manifest inspect`), nello stesso commit del re-pin.
- `TARGET_CPU`: default `x86-64-v3` (portabilità). `native` solo dopo la
  misura A/B documentata in `docs/build-from-source.md`.
- Prima di ogni build da milestone crea o aggiorna le note di rilascio in
  `reports/releases/release-notes-X.Y.Z.md`: per ogni issue risolta
  includi numero con link GitHub, titolo e breve descrizione del risultato
  verificato. Usa le stesse note per la pubblicazione autorizzata.
- Completare una issue o richiedere una build non autorizza mai una
  release. Tag Git, pubblicazione della stabile e aggiornamento di
  `latest` solo su richiesta esplicita di rilascio.

## Regole operative (vincolanti)

1. **Non toccare i servizi esterni al progetto.** Sullo stesso host H100
   vive lo stack unificato autoritario (`/data-raid0/projects/efestoai-h100-qwen4/unified/`:
   5 container gateway/auth/engine/dashboard/telemetry + engine PID +
   ~54 GiB GPU): resta **in esecuzione e intatto** durante lo sviluppo.
   La finestra di test del nuovo container single-image è autorizzata e
   va ripristinata a fine finestra (riavvio dello stack unificato se
   necessario). Gli altri container dell'host non si toccano.
2. **H100-only**: linux/x86_64 + Hopper sm_90a esclusivamente. L'installer
   rifiuta aarch64/GPU non-H100; ogni stage del Dockerfile è
   `--platform=linux/amd64`; il manifest dichiara `linux/amd64`. Nessuna
   altra architettura entra nella distribuzione.
3. **Nessuna modifica globale dell'host** senza autorizzazione esplicita:
   driver NVIDIA, CUDA di sistema, Docker daemon, hugepages, kernel,
   systemd, profili energetici, reboot, cancellazione modelli.
4. **Nessun token/credenziale nel repository.** Git PAT e Docker Hub PAT
   vivono solo in chat (file temporanei 0600 fuori dal repo, cancellati a
   fine campagna); `docker login --password-stdin`; la chiave API del
   servizio sta in `secrets/api-key` (0600) mai in repo/log/`docker inspect`.
5. **Nessun push/pubblicazione su remoti** senza autorizzazione.
6. **Nessun risultato sintetico o inventato**: ogni affermazione di
   test/benchmark deve derivare da output reali salvati in
   `benchmarks/results/<run-id>/` (il runner è resumable: stesso output
   dir = resume).
7. Modifiche al motore upstream solo tramite **patch minime** in
   `patches/h100-nvl/` (0001: accetta H100 NVL; 0002: `--served-name`
   alias `qwen4`), applicate al submodule; identificatori e commenti del
   codice in **inglese**. Nuove patch = nuovi file numerati, mai edit degli
   esistenti senza rebase documentato.
8. **README.md in inglese**, **README.it.md in italiano**, con selettore
   di lingua in apertura. Guide e report pubblici dei benchmark in
   entrambe le lingue, collegati dal README corrispondente; aggiornare
   insieme le due versioni mantenendo identici dati, grafici,
   configurazioni e limitazioni. Altra documentazione e report interni in
   italiano; commenti e identificatori in inglese; nessun termine cinese.
9. **Niente pesi nell'immagine, niente artefatti nella distribuzione**:
   il checkpoint (78,7 GB) vive su HF e viene montato `:ro`; i risultati
   dei benchmark restano nel repo (`.gitignore` esclude solo `*.h8`,
   `*.partial`, token, tmp, log).
10. Commit git piccoli e descrittivi; baseline prima di ogni modifica
    significativa. Se una fase è bloccata, procedere con le fasi
    indipendenti e documentare il blocco.

## Layout

- `upstream/perence/` — submodule git fissato a `a2c1e65` (motore
  Perence; crate `perence-h100`, `perence-hub`, `perence-probe`,
  `qwen4-server`, `perence-a100` per il codice HTTP condiviso).
- `patches/h100-nvl/` — patch specifiche H100 (0001 NVL, 0002 served-name).
- `scripts/` — `container-entrypoint.sh` (supervisore single-container),
  `gateway/` (nginx.conf, auth.py, live.py, engine.sh verbatim,
  dashboard-h100 + patch-ui.py), `doctor.sh`, `download-models.sh`,
  `verify-pins.sh`, `check-installer.sh`, `ci-static.sh`, `test-*.sh`,
  `run-benchmark.sh`, `benchmark-status.sh`, `publish-hf.sh`,
  `github-workflow/ghw.sh`.
- `tests/` — `installer/` (suite install.sh, no GPU), `bench/` (client
  benchmark su mock SSE, pytest), `github-workflow/` (protocollo, mock gh).
- `benchmarks/` — `protocol/` (README IT/EN + manifest checksum),
  `workloads/` (congelati, checksum invariati dal protocollo Thor),
  `runner/` (`h100_bench.py` + generatori), `results/<run-id>/`.
- `docs/` — architecture, build-from-source, config, checkpoint-h8,
  release, benchmark-history (IT), github-workflow (IT),
  huggingface-publication (IT), model-publishability-audit (IT);
  `assets/` logo.
- `deploy/docker-compose.yml` — compose dell'installer (tutti i `:?`
  obbligatori); `docker-compose.yml` (radice) — compose dev del repo con
  default `:-`; `install-manifest.json` — manifest release (pin);
  `install.sh` — installer one-command (pin `MANIFEST_SHA256`);
  `huggingface/manifest.json` + `SHA256SUMS` — fatti del checkpoint
  (sorgente per il manifest release); `configs/engine-defaults.yaml` —
  documentazione del profilo production validato.
- `.env.example` — template di configurazione; `.env` locale (segreti) da
  NON includere in un commit. `models/` — checkpoint (NON in commit; solo
  nel checkout principale, i worktree non li hanno).

## Comandi principali

Vedi `make help`. Flusso tipico: `make doctor` → `make build` (pin
verificati prima) → `make models` → `make models-check` → `make up` →
`make test-api` + `make test-security` + `make test-multimodal` +
`make test-agentic` → `make benchmark` → `make benchmark-status`.
Gate senza GPU: `make test-ci` (pins + bash -n + shellcheck + py_compile
+ pytest + compose config + ghw) e `make test-installer`.
Gate installer/manifest: `make check-installer`, `make verify-pins`.

## GitHub Agentic Workflow

Le issue affidate ad agenti AI seguono il protocollo descritto in
`docs/github-workflow.md` (motore: `scripts/github-workflow/ghw.sh`,
test: `make test-github-workflow`).

1. Ogni esecuzione di issue è subordinata al gate `ai:ready`
   (fail-closed; su qualunque fallimento si ferma).
2. Le transizioni verso `ai:ready` richiedono approvazione esplicita di
   utente/supervisore (nessuna autoapprovazione).
3. Gli agenti esecutori rispettano il protocollo (commenti di avvio e
   completamento, branch/worktree isolati, nessuna chiusura).
4. Completamento e verifica sono operazioni distinte: la verifica è
   indipendente (agente differente dall'implementatore).
5. Le issue non si chiudono prematuramente: chiusura = operazione
   separata e autorizzata.
6. **GitHub è la fonte autorevole di stato** (label `ai:*` + commenti);
   il journal locale serve solo per la riconciliazione.
