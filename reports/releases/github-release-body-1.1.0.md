# EfestoAI H100 Qwen4 1.1.0

**EN** · [IT](#italiano)

Gateway transport release: **HTTP default for new installations, optional
persistent TLS, transactional migration from 1.0.1 and reload-only
protocol reconfiguration** — plus the `labels-init` fix. Same engine,
same validated preset.

## What changed

- **Image**: `xcesco/efestoai-h100-qwen4:1.1.0` @
  `sha256:fc94e9e81c81a6a3906c1bd63256b12dd21cff2fdca16af78e6788c4cbd3e777`
  (linux/amd64, Hopper sm_90a; **single layer**; 0.64 GiB compressed /
  0.91 GiB extracted — same size class as 1.0.1).
- **Gateway transport (`gateway_transport_version=1`)**: new installs
  default to **HTTP**; **persistent TLS** is opt-in (SAN self-signed
  certificate at `secrets/tls/`, or your own PEM cert/key via
  `--tls-cert`/`--tls-key`). Installs migrated from 1.0.1 **keep HTTPS**.
  HTTP is plaintext: use a trusted isolated network, or choose TLS.
- **Transactional migration**: `install.sh --update` recreates the
  container once (transport compose + gateway), preserving the API key,
  the weights (sha-cache reuse — no re-download), custom `.env` settings
  and the protocol; backup directory + rollback on failed verification.
- **Reload-only reconfiguration**: `install.sh --reconfigure
  --http|--https` reloads nginx only — the engine is untouched
  (verified on H100: engine PID and container StartedAt unchanged,
  certificate reused byte-identical).
- **`labels-init` fix** (PR #6): explicit `--repo owner/name` targeting,
  fail-closed rc 2 with visible gh errors, idempotent; issue labels
  untouched.
- **Engine binary identical** to the verification build (14,001,920
  bytes; 66 differ from the 1.0.1 image build: ELF build-id + cubin
  source-table mtimes — same sources, toolchain and flags). The
  `release-1.0.0` campaign remains the reference; the verification
  campaign `verify-1.1.0-rc.1` confirms no regression (medians C1 445.1
  / C2 466.5 / C4 574.7 / C8 583.4 tok/s vs 406.6 / 405.6 / 567.8 /
  521.4).
- **Re-pinned**: manifest entry (`stable: 1.1.0`, remote digest,
  transport version) + `install.sh` checksum/version + Makefile default
  — same commit; `verify-pins.sh` 10/10 green. Older releases are not
  marked transport-capable.

## Issues resolved (independently verified)

- [#1 (EPIC)](https://github.com/xcesco/efestoai-h100-qwen4/issues/1) —
  HTTP by default, optional HTTPS and in-place transport reconfiguration:
  **GO** (in-situ migration + reload-only reconfigure verified on H100).
- [#2 (T01)](https://github.com/xcesco/efestoai-h100-qwen4/issues/2) —
  Gateway transport HTTP/TLS and compose contract: real-nginx suite 7/7,
  CI integration green on all three commits.
- [#3 (T02)](https://github.com/xcesco/efestoai-h100-qwen4/issues/3) —
  Installer HTTP default and transactional transport migration:
  installer suite 36/0, migration fixture 71/0, in-situ migration with
  backup/rollback.
- [#4 (T03)](https://github.com/xcesco/efestoai-h100-qwen4/issues/4) —
  Transport integration tests, release pins and bilingual setup docs:
  check-installer 9/9, verify-pins 10/10, README EN/IT in sync.
- [#5](https://github.com/xcesco/efestoai-h100-qwen4/issues/5) —
  Fix labels-init: explicit repository and fail-closed error reporting:
  mock suite 102/0, fail-closed rc 2, idempotent.

Independent verification (verifier ≠ implementer): report on branch
`verify-1.1.0-report`
(`reports/verification-report-1.1.0-rc1.md`).

## Install / update

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
# from 1.0.1 (idempotent; API key, weights and protocol preserved):
install.sh --update
# protocol change afterwards (nginx reload only):
install.sh --reconfigure --http    # or --https
```

Everything else (API, defaults, requirements) is unchanged from 1.0.1:
4 slots, 1,048,576-token shared KV pool, FP8 KV, DFlash2 auto, vision
on; OpenAI-compatible API with Bearer key and `/ui/` console.

Docs: [README](https://github.com/xcesco/efestoai-h100-qwen4) ·
[Release 1.0.1](https://github.com/xcesco/efestoai-h100-qwen4/releases/tag/1.0.1) ·
[Docker Hub](https://hub.docker.com/r/xcesco/efestoai-h100-qwen4)

---

<a id="italiano"></a>

**IT** — release di gateway transport: **HTTP di default per le nuove
installazioni, TLS persistente opzionale, migrazione transazionale dalla
1.0.1 e riconfigurazione del protocollo con solo reload** — più il fix
`labels-init`. Stesso motore, stesso preset validato.

- **Immagine**: `xcesco/efestoai-h100-qwen4:1.1.0` @ `sha256:fc94e9e8…`
  (linux/amd64; **layer singolo**; 0,64 GiB compressa / 0,91 GiB
  estratta — stessa classe dimensionale della 1.0.1).
- **Gateway transport (`gateway_transport_version=1`)**: le nuove
  installazioni usano **HTTP** di default; **TLS persistente** opzionale
  (certificato self-signed con SAN in `secrets/tls/`, oppure il tuo
  certificato/key PEM via `--tls-cert`/`--tls-key`). Le installazioni
  migrate dalla 1.0.1 **tengono HTTPS**. HTTP è plaintext: rete fidata e
  isolata, oppure TLS.
- **Migrazione transazionale**: `install.sh --update` ricrea il container
  una volta (compose transport + gateway), preservando chiave API,
  pesi (sha-cache riutilizzata — nessun re-download), impostazioni custom
  `.env` e protocollo; directory di backup + rollback su verifica
  fallita.
- **Riconfigurazione reload-only**: `install.sh --reconfigure
  --http|--https` ricarica solo nginx — motore intatto (verificato su
  H100: PID engine e StartedAt del container invariati, certificato
  riutilizzato byte-identico).
- **Fix `labels-init`** (PR #6): target esplicito `--repo owner/name`,
  fail-closed rc 2 con errori gh visibili, idempotente; label issue non
  toccate.
- **Binario del motore identico** alla build di verifica (14.001.920
  byte; 66 differiti dal build immagine 1.0.1: build-id ELF + mtime
  della tabella sorgenti del cubin — stessi sorgenti, toolchain e flag).
  La campagna `release-1.0.0` resta il riferimento; la campagna di
  verifica `verify-1.1.0-rc.1` conferma l'assenza di regressioni
  (mediane C1 445,1 / C2 466,5 / C4 574,7 / C8 583,4 tok/s vs 406,6 /
  405,6 / 567,8 / 521,4).
- **Re-pin**: voce manifest (`stable: 1.1.0`, digest remoto, versione
  transport) + checksum/versione di `install.sh` + default del Makefile
  — stesso commit; `verify-pins.sh` 10/10 verde. Le release precedenti
  non sono marcate transport-capable.

Issue risolte (verificate indipendentemente): #1 (EPIC) GO; #2 (T01)
suite nginx reale 7/7 + CI verde; #3 (T02) installer 36/0 + fixture
71/0 + migrazione in situ con backup/rollback; #4 (T03) check-installer
9/9 + verify-pins 10/10 + README EN/IT allineati; #5 suite mock 102/0 +
fail-closed rc 2 + idempotente. Verifica indipendente (verificatore ≠
implementatore): report sul ramo `verify-1.1.0-report`
(`reports/verification-report-1.1.0-rc1.md`).

Installazione/aggiornamento come sopra (dalla 1.0.1: `install.sh
--update`, idempotente; chiave, pesi e protocollo preservati; cambio
protocollo con `--reconfigure`, solo reload nginx). API, default e
requisiti invariati rispetto alla 1.0.1.

Docs: [README.it](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/README.it.md) ·
[Release 1.0.1](https://github.com/xcesco/efestoai-h100-qwen4/releases/tag/1.0.1) ·
[Docker Hub](https://hub.docker.com/r/xcesco/efestoai-h100-qwen4)